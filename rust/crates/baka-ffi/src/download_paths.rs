//! iOS download index migration. Only relative, rooted locations are active.
//! The OS supplies the current directories; old files are never moved/deleted.

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::collections::{HashMap, HashSet};
use std::ffi::c_char;
use std::path::Path;

const INVALID: &str = "download_storage_invalid";
const SCOPE: &str = "download_directory_scope";
const UNAVAILABLE: &str = "download_path_unavailable";
const DEFAULT_RELATIVE: &str = "Music/BakaMusic";

#[derive(Clone, Deserialize, Serialize)]
#[serde(tag = "root", rename_all = "snake_case", deny_unknown_fields)]
enum Location {
    ApplicationSupport { path: String },
    Documents { path: String },
    LegacyMusic { path: String },
    // Quarantine preserves the exact old value, never a usable filesystem path.
    Unresolved { original: Value },
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Snapshot {
    schema: u32,
    directory: Location,
    tasks: Vec<Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    unresolved_directory: Option<String>,
}

#[derive(Deserialize)]
struct Request {
    support: String,
    documents: String,
    #[serde(flatten)]
    command: Command,
}

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
enum Command {
    Restore {
        snapshot: Option<String>,
        legacy_directory: Option<String>,
        legacy_tasks: Option<String>,
    },
    WriteTasks {
        snapshot: String,
        tasks: Vec<Value>,
    },
    SetDirectory {
        snapshot: String,
        path: String,
    },
}

struct Roots {
    support: String,
    documents: String,
    container: String,
    legacy: String,
}

fn valid_relative(path: &str, directory: bool) -> bool {
    (directory && path.is_empty())
        || (!path.is_empty()
            && path.split('/').all(|part| {
                !part.is_empty()
                    && part != "."
                    && part != ".."
                    && !part
                        .chars()
                        .any(|c| c.is_control() || c == '\\' || c == ':')
            }))
}

fn absolute(raw: &str) -> Option<String> {
    // Drive roots are useful for host fixtures. They only match a drive root
    // supplied by the OS; they never match an iOS container on a device.
    let drive = raw.as_bytes().get(1) == Some(&b':')
        && raw.as_bytes().first().is_some_and(u8::is_ascii_alphabetic);
    let path = if drive {
        raw.replace('\\', "/")
    } else {
        raw.to_owned()
    };
    let prefix = if drive && path.as_bytes().get(2) == Some(&b'/') {
        3
    } else if path.starts_with('/') {
        1
    } else {
        return None;
    };
    let path = path.trim_end_matches('/');
    (path.len() > prefix && valid_relative(&path[prefix..], false)).then(|| path.to_owned())
}

fn comparable(path: &str) -> &str {
    if path.starts_with("/private/var/") {
        &path[8..]
    } else {
        path
    }
}

fn below<'a>(path: &'a str, root: &str) -> Option<&'a str> {
    let path = comparable(path);
    let root = comparable(root);
    if path == root {
        Some("")
    } else {
        path.strip_prefix(root)?.strip_prefix('/')
    }
}

fn valid_uuid(value: &str) -> bool {
    value.len() == 36
        && value.bytes().enumerate().all(|(index, byte)| {
            if [8, 13, 18, 23].contains(&index) {
                byte == b'-'
            } else {
                byte.is_ascii_hexdigit()
            }
        })
}

fn old_container_suffix(path: &str) -> Option<&str> {
    let (prefix, rest) = comparable(path).rsplit_once("/Containers/Data/Application/")?;
    // Recognize real device/Simulator layouts, not arbitrary '*Music*' suffixes.
    let simulator = prefix
        .rsplit_once("/CoreSimulator/Devices/")
        .and_then(|(_, tail)| tail.strip_suffix("/data"))
        .is_some_and(valid_uuid);
    if prefix != "/var/mobile" && !simulator {
        return None;
    }
    let (identifier, suffix) = rest.split_once('/')?;
    valid_uuid(identifier).then_some(suffix)
}

impl Roots {
    fn new(support: &str, documents: &str) -> Result<Self, String> {
        let support = absolute(support).ok_or(SCOPE)?;
        let documents = absolute(documents).ok_or(SCOPE)?;
        let container = support
            .strip_suffix("/Library/Application Support")
            .ok_or(SCOPE)?;
        let document_container = documents.strip_suffix("/Documents").ok_or(SCOPE)?;
        if comparable(container) != comparable(document_container) {
            return Err(SCOPE.into());
        }
        Ok(Self {
            container: container.to_owned(),
            legacy: format!("{container}/Music/BakaMusic"),
            support,
            documents,
        })
    }

    fn encode(&self, path: &str, old_container: bool, directory: bool) -> Option<Location> {
        let path = absolute(path)?;
        let location = if let Some(relative) = below(&path, &self.support) {
            Location::ApplicationSupport {
                path: relative.into(),
            }
        } else if let Some(relative) = below(&path, &self.documents) {
            Location::Documents {
                path: relative.into(),
            }
        } else if let Some(relative) = below(&path, &self.legacy) {
            Location::LegacyMusic {
                path: relative.into(),
            }
        } else if old_container {
            let suffix = old_container_suffix(&path)?;
            if let Some(relative) = below(suffix, "Library/Application Support") {
                Location::ApplicationSupport {
                    path: relative.into(),
                }
            } else if let Some(relative) = below(suffix, "Documents") {
                Location::Documents {
                    path: relative.into(),
                }
            } else if let Some(relative) = below(suffix, "Music/BakaMusic") {
                Location::LegacyMusic {
                    path: relative.into(),
                }
            } else {
                return None;
            }
        } else {
            return None;
        };
        valid_location(&location, directory).ok()?;
        Some(location)
    }

    fn resolve(&self, location: &Location, directory: bool) -> Result<Option<String>, String> {
        valid_location(location, directory)?;
        let (root, path) = match location {
            Location::ApplicationSupport { path } => (&self.support, path),
            Location::Documents { path } => (&self.documents, path),
            Location::LegacyMusic { path } => (&self.legacy, path),
            Location::Unresolved { .. } => return Ok(None),
        };
        let full = if path.is_empty() {
            root.clone()
        } else {
            format!("{root}/{path}")
        };
        // Trust the OS container anchor (e.g. /var itself is an Apple symlink),
        // but never follow links in app-controlled descendants. Missing files
        // are valid locations; completion/existence is checked by the service.
        let relative = below(&full, &self.container).ok_or(SCOPE)?;
        let mut current = Path::new(&self.container).to_path_buf();
        for part in relative.split('/') {
            current.push(part);
            match std::fs::symlink_metadata(&current) {
                Ok(metadata) if metadata.file_type().is_symlink() => return Err(UNAVAILABLE.into()),
                Ok(_) => (),
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => break,
                Err(_) => return Err(UNAVAILABLE.into()),
            }
        }
        Ok(Some(full))
    }
}

fn valid_location(location: &Location, directory: bool) -> Result<(), String> {
    match location {
        Location::ApplicationSupport { path }
        | Location::Documents { path }
        | Location::LegacyMusic { path }
            if valid_relative(path, directory) =>
        {
            Ok(())
        }
        Location::Unresolved { .. } if !directory => Ok(()),
        _ => Err(INVALID.into()),
    }
}

fn default_location() -> Location {
    Location::ApplicationSupport {
        path: DEFAULT_RELATIVE.into(),
    }
}

fn task_object(task: &Value) -> Result<&Map<String, Value>, String> {
    let object = task.as_object().ok_or(INVALID)?;
    if object
        .get("id")
        .and_then(Value::as_str)
        .is_none_or(str::is_empty)
        || !object.get("track").is_some_and(Value::is_object)
        || ["receivedBytes", "totalBytes"].iter().any(|key| {
            object
                .get(*key)
                .is_some_and(|value| !value.is_null() && !value.is_number())
        })
        || object
            .get("requestedQuality")
            .is_some_and(|v| !v.is_null() && !v.is_string())
        || object
            .get("warnings")
            .is_some_and(|v| !v.is_null() && !v.is_array())
    {
        return Err(INVALID.into());
    }
    Ok(object)
}

fn task_location(task: &Value) -> Result<Location, String> {
    serde_json::from_value(task.get("fileLocation").cloned().ok_or(INVALID)?)
        .map_err(|_| INVALID.into())
}

fn validate_snapshot(snapshot: &Snapshot) -> Result<(), String> {
    if snapshot.schema != 1 {
        return Err("download_storage_version".into());
    }
    if !matches!(
        snapshot.directory,
        Location::ApplicationSupport { .. } | Location::Documents { .. }
    ) {
        return Err(INVALID.into());
    }
    valid_location(&snapshot.directory, true)?;
    let mut ids = HashSet::new();
    for task in &snapshot.tasks {
        let object = task_object(task)?;
        if object.contains_key("filePath") || !ids.insert(object["id"].as_str().unwrap()) {
            return Err(INVALID.into());
        }
        valid_location(&task_location(task)?, false)?;
    }
    Ok(())
}

fn read_snapshot(raw: &str) -> Result<Snapshot, String> {
    let snapshot: Snapshot = serde_json::from_str(raw).map_err(|_| INVALID)?;
    validate_snapshot(&snapshot)?;
    Ok(snapshot)
}

fn migrate(
    roots: &Roots,
    directory: Option<String>,
    tasks: Option<String>,
) -> Result<Snapshot, String> {
    let mut unresolved_directory = None;
    let directory = match directory {
        None => default_location(),
        Some(raw) => match roots.encode(&raw, true, true) {
            Some(Location::LegacyMusic { path }) => Location::ApplicationSupport {
                path: if path.is_empty() {
                    DEFAULT_RELATIVE.into()
                } else {
                    format!("{DEFAULT_RELATIVE}/{path}")
                },
            },
            Some(location) => location,
            None => {
                unresolved_directory = Some(raw);
                default_location()
            }
        },
    };
    let mut tasks: Vec<Value> = match tasks.filter(|raw| !raw.is_empty()) {
        Some(raw) => serde_json::from_str(&raw).map_err(|_| INVALID)?,
        None => vec![],
    };
    for task in &mut tasks {
        task_object(task)?;
        let object = task.as_object_mut().unwrap();
        let original = object.remove("filePath").unwrap_or(Value::Null);
        let location = original
            .as_str()
            .and_then(|raw| roots.encode(raw, true, false))
            .unwrap_or(Location::Unresolved { original });
        object.insert(
            "fileLocation".into(),
            serde_json::to_value(location).map_err(|_| INVALID)?,
        );
    }
    let snapshot = Snapshot {
        schema: 1,
        directory,
        tasks,
        unresolved_directory,
    };
    validate_snapshot(&snapshot)?;
    Ok(snapshot)
}

fn render(snapshot: &Snapshot, roots: &Roots) -> Result<Value, String> {
    validate_snapshot(snapshot)?;
    let directory = roots.resolve(&snapshot.directory, true)?.ok_or(SCOPE)?;
    let mut tasks = snapshot.tasks.clone();
    for task in &mut tasks {
        let path = roots.resolve(&task_location(task)?, false).ok().flatten();
        let object = task.as_object_mut().unwrap();
        object.remove("fileLocation");
        object.insert("filePath".into(), path.clone().unwrap_or_default().into());
        if path.is_none() {
            object.insert("state".into(), "failed".into());
            object.insert("pathUnavailable".into(), true.into());
        }
    }
    Ok(json!({
        "snapshot": serde_json::to_string(snapshot).map_err(|_| INVALID)?,
        "directory": directory,
        "tasks": tasks,
        "directoryReset": snapshot.unresolved_directory.is_some(),
    }))
}

fn execute(request: Request) -> Result<Value, String> {
    let roots = Roots::new(&request.support, &request.documents)?;
    let snapshot = match request.command {
        Command::Restore {
            snapshot,
            legacy_directory,
            legacy_tasks,
        } => match snapshot {
            Some(raw) => read_snapshot(&raw)?,
            None => migrate(&roots, legacy_directory, legacy_tasks)?,
        },
        Command::WriteTasks { snapshot, tasks } => {
            let mut snapshot = read_snapshot(&snapshot)?;
            let previous: HashMap<_, _> = snapshot
                .tasks
                .iter()
                .map(|task| {
                    Ok((
                        task["id"].as_str().unwrap().to_owned(),
                        task_location(task)?,
                    ))
                })
                .collect::<Result<_, String>>()?;
            let mut encoded = Vec::with_capacity(tasks.len());
            for mut task in tasks {
                task_object(&task)?;
                let object = task.as_object_mut().unwrap();
                let raw = object.remove("filePath").ok_or(INVALID)?;
                let raw = raw.as_str().ok_or(INVALID)?;
                let location = if raw.is_empty() {
                    // A quarantined/linked path stays inert. Preserve its old
                    // reference even though runtime models expose no pathname.
                    object.insert("state".into(), "failed".into());
                    previous
                        .get(object["id"].as_str().unwrap())
                        .cloned()
                        .ok_or(INVALID)?
                } else {
                    roots.encode(raw, false, false).ok_or(SCOPE)?
                };
                object.remove("pathUnavailable");
                object.insert(
                    "fileLocation".into(),
                    serde_json::to_value(location).map_err(|_| INVALID)?,
                );
                encoded.push(task);
            }
            snapshot.tasks = encoded;
            snapshot
        }
        Command::SetDirectory { snapshot, path } => {
            let mut snapshot = read_snapshot(&snapshot)?;
            let location = roots.encode(&path, false, true).ok_or(SCOPE)?;
            if !matches!(
                location,
                Location::ApplicationSupport { .. } | Location::Documents { .. }
            ) {
                return Err(SCOPE.into());
            }
            roots.resolve(&location, true)?;
            snapshot.directory = location;
            snapshot.unresolved_directory = None;
            snapshot
        }
    };
    render(&snapshot, &roots)
}

/// Resolve/migrate an iOS download index. This performs no filesystem writes.
/// # Safety
/// `input` is a NUL-terminated UTF-8 JSON string. Free output with baka_string_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_ios_download_paths(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { super::read_str(input, "input")? };
        if raw.len() > 32 * 1024 * 1024 {
            return Err(INVALID.to_owned());
        }
        let request: Request = serde_json::from_str(&raw).map_err(|_| INVALID.to_owned())?;
        super::to_c_string(execute(request)?.to_string())
    });
    match result {
        Ok(Ok(output)) => output,
        other => {
            super::set_last_error(match other {
                Ok(Err(error)) => error,
                _ => "download_storage_panic".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const CURRENT: &str =
        "/var/mobile/Containers/Data/Application/22222222-2222-4222-8222-222222222222";
    const OLD: &str =
        "/var/mobile/Containers/Data/Application/11111111-1111-4111-8111-111111111111";

    fn call(mut command: Value) -> Result<Value, String> {
        command["support"] = format!("{CURRENT}/Library/Application Support").into();
        command["documents"] = format!("{CURRENT}/Documents").into();
        execute(serde_json::from_value(command).unwrap())
    }

    fn task(id: &str, path: &str) -> Value {
        json!({
            "id": id, "track": {"id": 7, "title": "歌曲", "private": {"keep": true}},
            "platform": "fixture", "url": "https://example.test/audio", "quality": "flac",
            "requestedQuality": "320k", "state": "completed", "filePath": path,
            "receivedBytes": 42, "totalBytes": 42, "warnings": ["keep warning"],
        })
    }

    fn restore(directory: Option<String>, tasks: Vec<Value>) -> Value {
        call(
            json!({"operation": "restore", "legacy_directory": directory,
            "legacy_tasks": serde_json::to_string(&tasks).unwrap()}),
        )
        .unwrap()
    }

    fn stored(result: &Value) -> Value {
        serde_json::from_str(result["snapshot"].as_str().unwrap()).unwrap()
    }

    #[test]
    fn default_is_application_support_without_a_container_identity_in_storage() {
        let result = restore(None, vec![]);
        assert_eq!(
            result["directory"],
            format!("{CURRENT}/Library/Application Support/Music/BakaMusic")
        );
        assert_eq!(
            stored(&result)["directory"],
            json!({"root": "application_support", "path": "Music/BakaMusic"})
        );
        assert!(!result["snapshot"].as_str().unwrap().contains(CURRENT));
        assert_eq!(result["directoryReset"], false);
    }

    #[test]
    fn old_default_is_rebased_but_existing_files_keep_the_legacy_root() {
        let result = restore(
            Some(format!("{OLD}/Music/BakaMusic/")),
            vec![task(
                "legacy",
                &format!("{OLD}/Music/BakaMusic/歌曲 #1 + 50%.flac"),
            )],
        );
        assert_eq!(
            result["directory"],
            format!("{CURRENT}/Library/Application Support/Music/BakaMusic")
        );
        assert_eq!(
            result["tasks"][0]["filePath"],
            format!("{CURRENT}/Music/BakaMusic/歌曲 #1 + 50%.flac")
        );
        assert_eq!(
            stored(&result)["tasks"][0]["fileLocation"],
            json!({"root":"legacy_music", "path":"歌曲 #1 + 50%.flac"})
        );
        assert!(!result["snapshot"].as_str().unwrap().contains(OLD));
    }

    #[test]
    fn current_private_alias_and_previous_support_and_documents_paths_are_recognized() {
        let result = restore(
            Some(format!("/private{OLD}/Documents/Downloads")),
            vec![
                task(
                    "support",
                    &format!(
                        "/private{OLD}/Library/Application Support/Music/BakaMusic/Album/A.mp3"
                    ),
                ),
                task("docs", &format!("{OLD}/Documents/Downloads/B.flac")),
                task(
                    "current",
                    &format!("/private{CURRENT}/Library/Application Support/音频/C.mp3"),
                ),
            ],
        );
        assert_eq!(
            result["directory"],
            format!("{CURRENT}/Documents/Downloads")
        );
        assert_eq!(
            result["tasks"][0]["filePath"],
            format!("{CURRENT}/Library/Application Support/Music/BakaMusic/Album/A.mp3")
        );
        assert_eq!(
            stored(&result)["tasks"][1]["fileLocation"]["root"],
            "documents"
        );
        assert_eq!(
            stored(&result)["tasks"][2]["fileLocation"]["path"],
            "音频/C.mp3"
        );
    }

    #[test]
    fn simulator_layout_needs_both_real_uuid_components() {
        let prefix = "/Users/Fixture/Library/Developer/CoreSimulator/Devices/33333333-3333-4333-8333-333333333333/data/Containers/Data/Application/11111111-1111-4111-8111-111111111111";
        let result = restore(
            None,
            vec![task("sim", &format!("{prefix}/Music/BakaMusic/A.mp3"))],
        );
        assert_eq!(
            stored(&result)["tasks"][0]["fileLocation"]["root"],
            "legacy_music"
        );
        let wrong = prefix.replace("33333333-3333-4333-8333-333333333333", "not-a-device");
        let result = restore(
            None,
            vec![task("sim", &format!("{wrong}/Music/BakaMusic/A.mp3"))],
        );
        assert_eq!(result["tasks"][0]["pathUnavailable"], true);
    }

    #[test]
    fn relative_snapshot_survives_a_second_container_change_and_preserves_payloads() {
        let original = task(
            "numeric-id",
            &format!("{OLD}/Library/Application Support/Music/BakaMusic/A.mp3"),
        );
        let first = restore(None, vec![original.clone()]);
        let next = CURRENT.replace("22222222", "44444444");
        let result = execute(serde_json::from_value(json!({
            "support": format!("{next}/Library/Application Support"),
            "documents": format!("{next}/Documents"), "operation":"restore", "snapshot":first["snapshot"],
            // A new-format snapshot is authoritative; stale old keys are ignored.
            "legacy_directory": "/outside", "legacy_tasks": "broken old backup",
        })).unwrap()).unwrap();
        assert_eq!(
            result["tasks"][0]["filePath"],
            format!("{next}/Library/Application Support/Music/BakaMusic/A.mp3")
        );
        for key in [
            "id",
            "track",
            "platform",
            "url",
            "quality",
            "requestedQuality",
            "warnings",
            "receivedBytes",
            "totalBytes",
            "state",
        ] {
            assert_eq!(result["tasks"][0][key], original[key]);
        }
        assert_eq!(result["snapshot"], first["snapshot"]);
    }

    #[test]
    fn unknown_paths_are_quarantined_without_suffix_guessing_or_automatic_io() {
        for path in [
            "/other/Library/Application Support/Music/BakaMusic/A.mp3".to_owned(),
            format!("{OLD}/Documents-other/A.mp3"),
            format!("{OLD}/Music/BakaMusic-other/A.mp3"),
            format!("{OLD}/Library/Application Support/Music/../A.mp3"),
            "file:///var/mobile/A.mp3".to_owned(),
            "content://provider/A.mp3".to_owned(),
            "relative/A.mp3".to_owned(),
            format!("{OLD}/Library/Application Support/evil\\A.mp3"),
            format!("{OLD}/Documents/A\0.mp3"),
        ] {
            let result = restore(Some(path.clone()), vec![task("unknown", &path)]);
            assert_eq!(result["tasks"][0]["filePath"], "", "{path}");
            assert_eq!(result["tasks"][0]["state"], "failed");
            assert_eq!(result["tasks"][0]["pathUnavailable"], true);
            assert_eq!(
                stored(&result)["tasks"][0]["fileLocation"]["original"],
                path
            );
            assert_eq!(result["directoryReset"], true);
            let saved = call(json!({"operation":"write_tasks", "snapshot":result["snapshot"], "tasks":result["tasks"]})).unwrap();
            assert_eq!(
                stored(&saved)["tasks"][0]["fileLocation"],
                stored(&result)["tasks"][0]["fileLocation"]
            );
        }
    }

    #[test]
    fn malformed_or_future_snapshots_and_duplicate_ids_stop_before_replacement() {
        for raw in ["not json", "[]", "null"] {
            assert!(call(json!({"operation":"restore", "snapshot":raw})).is_err());
            assert!(
                call(json!({"operation":"restore", "legacy_tasks":raw})).is_err() || raw == "[]"
            );
        }
        let result = restore(None, vec![]);
        let mut snapshot = stored(&result);
        snapshot["schema"] = 2.into();
        assert_eq!(
            call(json!({"operation":"restore", "snapshot":snapshot.to_string()})).unwrap_err(),
            "download_storage_version"
        );
        let record = task("same", &format!("{OLD}/Documents/A.mp3"));
        assert!(
            call(
                json!({"operation":"restore", "legacy_tasks":json!([record, record]).to_string()})
            )
            .is_err()
        );
        for broken in [json!({"id":"broken", "track":0}), json!(42)] {
            assert!(
                call(json!({"operation":"restore", "legacy_tasks":json!([broken]).to_string()}))
                    .is_err()
            );
        }
    }

    #[test]
    fn stored_relative_paths_reject_traversal_absolute_backslash_and_empty_files() {
        let result = restore(None, vec![task("a", &format!("{OLD}/Documents/A.mp3"))]);
        for path in [
            "../A.mp3",
            "a/../../A.mp3",
            "/A.mp3",
            "a//A.mp3",
            "./A.mp3",
            "a\\A.mp3",
            "a:A.mp3",
            "",
            "A.mp3/",
        ] {
            let mut snapshot = stored(&result);
            snapshot["tasks"][0]["fileLocation"]["path"] = path.into();
            assert!(
                call(json!({"operation":"restore", "snapshot":snapshot.to_string()})).is_err(),
                "{path}"
            );
        }
        let mut snapshot = stored(&result);
        snapshot["tasks"][0]["fileLocation"]["root"] = "future_root".into();
        assert!(call(json!({"operation":"restore", "snapshot":snapshot.to_string()})).is_err());
    }

    #[test]
    fn directory_updates_only_use_current_os_roots_and_leave_task_locations_unchanged() {
        let result = restore(
            None,
            vec![task("old", &format!("{OLD}/Music/BakaMusic/A.mp3"))],
        );
        for path in [
            format!("{OLD}/Documents/new"),
            format!("{CURRENT}/Music/BakaMusic"),
            "/outside".into(),
            format!("{CURRENT}/Documents/../Library"),
        ] {
            assert!(
                call(
                    json!({"operation":"set_directory", "snapshot":result["snapshot"], "path":path})
                )
                .is_err()
            );
        }
        let changed = call(
            json!({"operation":"set_directory", "snapshot":result["snapshot"],
            "path": format!("{CURRENT}/Library/Application Support/Music/BakaMusic/选集/")}),
        )
        .unwrap();
        assert_eq!(stored(&changed)["tasks"], stored(&result)["tasks"]);
        let saved = call(json!({"operation":"write_tasks", "snapshot":changed["snapshot"], "tasks":result["tasks"]})).unwrap();
        assert_eq!(saved["directory"], changed["directory"]);
        assert_eq!(saved["tasks"], result["tasks"]);
    }

    #[test]
    fn mismatched_os_directories_are_rejected() {
        assert!(
            Roots::new(
                &format!("{CURRENT}/Library/Application Support"),
                &format!("{OLD}/Documents")
            )
            .is_err()
        );
        assert!(Roots::new("relative/support", "relative/Documents").is_err());
        assert!(
            Roots::new(
                &format!("{CURRENT}/Library/Application Support"),
                &format!("/private{CURRENT}/Documents")
            )
            .is_ok()
        );
    }

    #[test]
    fn path_resolution_does_not_move_create_or_change_existing_media() {
        let temporary = tempfile::tempdir().unwrap();
        let root = temporary.path().to_str().unwrap().replace('\\', "/");
        let legacy = temporary.path().join("Music/BakaMusic");
        std::fs::create_dir_all(&legacy).unwrap();
        std::fs::write(legacy.join("A.mp3"), b"audio").unwrap();
        std::fs::write(legacy.join("A.lrc"), b"lyrics").unwrap();
        std::fs::write(legacy.join(".A.123.part"), b"partial").unwrap();
        let result = execute(serde_json::from_value(json!({
            "support": format!("{root}/Library/Application Support"), "documents":format!("{root}/Documents"),
            "operation":"restore", "legacy_directory":format!("{root}/Music/BakaMusic"),
            "legacy_tasks":json!([task("a", &format!("{root}/Music/BakaMusic/A.mp3"))]).to_string(),
        })).unwrap()).unwrap();
        assert_eq!(
            result["tasks"][0]["filePath"],
            format!("{root}/Music/BakaMusic/A.mp3")
        );
        assert!(!temporary.path().join("Library").exists());
        assert_eq!(std::fs::read(legacy.join("A.mp3")).unwrap(), b"audio");
        assert_eq!(std::fs::read(legacy.join("A.lrc")).unwrap(), b"lyrics");
        assert_eq!(
            std::fs::read(legacy.join(".A.123.part")).unwrap(),
            b"partial"
        );
    }

    #[test]
    fn app_controlled_symlinks_are_inert_and_do_not_touch_their_target() {
        let temporary = tempfile::tempdir().unwrap();
        let container = temporary.path().join("container");
        let outside = temporary.path().join("outside");
        let support = container.join("Library/Application Support");
        std::fs::create_dir_all(&support).unwrap();
        std::fs::create_dir_all(&outside).unwrap();
        std::fs::write(outside.join("A.mp3"), b"untouched").unwrap();
        let link = support.join("linked");
        #[cfg(windows)]
        std::os::windows::fs::symlink_dir(&outside, &link).unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink(&outside, &link).unwrap();
        let roots = Roots::new(
            support.to_str().unwrap(),
            container.join("Documents").to_str().unwrap(),
        )
        .unwrap();
        let snapshot = migrate(
            &roots,
            None,
            Some(json!([task("linked", link.join("A.mp3").to_str().unwrap())]).to_string()),
        )
        .unwrap();
        let result = render(&snapshot, &roots).unwrap();
        assert_eq!(result["tasks"][0]["filePath"], "");
        assert_eq!(result["tasks"][0]["pathUnavailable"], true);
        assert!(
            roots
                .resolve(
                    &Location::ApplicationSupport {
                        path: "linked".into()
                    },
                    true
                )
                .is_err()
        );
        assert_eq!(std::fs::read(outside.join("A.mp3")).unwrap(), b"untouched");
    }

    #[test]
    fn ffi_owns_json_outputs_and_reports_errors_without_panicking() {
        use std::ffi::{CStr, CString};
        let input = CString::new(
            json!({"support":format!("{CURRENT}/Library/Application Support"),
            "documents":format!("{CURRENT}/Documents"), "operation":"restore"})
            .to_string(),
        )
        .unwrap();
        unsafe {
            let output = baka_ios_download_paths(input.as_ptr());
            assert!(!output.is_null());
            let parsed: Value = serde_json::from_slice(CStr::from_ptr(output).to_bytes()).unwrap();
            assert_eq!(parsed["tasks"], json!([]));
            crate::baka_string_free(output);
            assert!(baka_ios_download_paths(std::ptr::null()).is_null());
            let error = crate::baka_last_error();
            assert!(!error.is_null());
            crate::baka_string_free(error);
        }
    }
}
