//! Global persisted controls; DSP sessions are independently owned by each sink.
#[cfg(target_os = "android")]
mod jni;
mod models;
#[cfg(any(target_os = "android", test))]
pub(super) mod pcm;

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    io::{Read, Write},
    path::PathBuf,
    sync::{LazyLock, Mutex},
};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) enum Mode {
    #[default]
    Default,
    Front,
    Wide,
    Upmix,
}
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) enum Headphones {
    #[default]
    Earbuds,
    OnEar,
    OverEar,
}
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Preferences {
    pub enabled: bool,
    pub mode: Mode,
    pub headphones: Headphones,
}
#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Saved {
    version: u32,
    preferences: Preferences,
}
#[derive(Default)]
struct Store {
    directory: Option<PathBuf>,
    prefs: Preferences,
    restore_error: bool,
}
static STORE: LazyLock<Mutex<Store>> = LazyLock::new(|| Mutex::new(Store::default()));

#[cfg(target_os = "android")]
pub(super) fn preferences() -> Preferences {
    STORE.lock().unwrap_or_else(|p| p.into_inner()).prefs
}
#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", deny_unknown_fields)]
enum Command {
    Open { directory: PathBuf },
    Get,
    Set { preferences: Preferences },
}

pub(super) fn command(value: Value) -> Result<Value, String> {
    let request: Command = serde_json::from_value(value).map_err(|_| "hpx_invalid_command")?;
    let mut store = STORE.lock().map_err(|_| "hpx_settings_unavailable")?;
    execute(&mut store, request)
}
fn execute(store: &mut Store, request: Command) -> Result<Value, String> {
    match request {
        Command::Open { directory } => {
            if !directory.is_absolute() {
                return Err("hpx_invalid_directory".into());
            }
            if store
                .directory
                .as_ref()
                .is_some_and(|old| old != &directory)
            {
                return Err("hpx_settings_already_open".into());
            }
            if store.directory.is_none() {
                std::fs::create_dir_all(&directory).map_err(|_| "hpx_storage_unavailable")?;
                let path = directory.join("preferences.json");
                match std::fs::File::open(path) {
                    Ok(file) => {
                        let mut raw = Vec::new();
                        let loaded = file
                            .take(4097)
                            .read_to_end(&mut raw)
                            .ok()
                            .filter(|_| raw.len() <= 4096)
                            .and_then(|_| serde_json::from_slice::<Saved>(&raw).ok())
                            .filter(|saved| saved.version == 1);
                        if let Some(saved) = loaded {
                            store.prefs = saved.preferences;
                        } else {
                            store.restore_error = true;
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                    Err(_) => return Err("hpx_storage_unavailable".into()),
                }
                store.directory = Some(directory);
            }
        }
        Command::Get => {}
        Command::Set { preferences } => {
            let dir = store.directory.as_ref().ok_or("hpx_settings_not_open")?;
            // Preparation occurs on the settings worker, never in a PCM write.
            if preferences.enabled {
                models::prepare(48000, 2, preferences)?;
            }
            let saved = Saved {
                version: 1,
                preferences,
            };
            let raw = serde_json::to_vec(&saved).map_err(|_| "hpx_save_failed")?;
            let mut file = tempfile::NamedTempFile::new_in(dir).map_err(|_| "hpx_save_failed")?;
            file.write_all(&raw)
                .and_then(|_| file.as_file().sync_all())
                .map_err(|_| "hpx_save_failed")?;
            file.persist(dir.join("preferences.json"))
                .map_err(|_| "hpx_save_failed")?;
            store.prefs = preferences;
            store.restore_error = false;
        }
    }
    Ok(json!({"preferences":store.prefs,"restoreError":store.restore_error}))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn unknown_settings_and_invalid_modes_are_rejected() {
        for raw in [
            json!({"op":"set","preferences":{"enabled":true,"mode":"other","headphones":"earbuds"}}),
            json!({"op":"set","preferences":{"enabled":true,"mode":"default","headphones":"earbuds","path":"x"}}),
        ] {
            assert!(serde_json::from_value::<Command>(raw).is_err());
        }
    }
    #[test]
    fn persistence_round_trip_and_corrupt_restore_preserves_file() {
        let directory = tempfile::tempdir().unwrap();
        let open = || Command::Open {
            directory: directory.path().to_owned(),
        };
        let mut store = Store::default();
        execute(&mut store, open()).unwrap();
        let prefs = Preferences {
            mode: Mode::Wide,
            headphones: Headphones::OverEar,
            ..Preferences::default()
        };
        execute(&mut store, Command::Set { preferences: prefs }).unwrap();
        let mut restored = Store::default();
        execute(&mut restored, open()).unwrap();
        assert_eq!(restored.prefs, prefs);
        let path = directory.path().join("preferences.json");
        std::fs::write(&path, b"corrupt").unwrap();
        let mut corrupted = Store::default();
        execute(&mut corrupted, open()).unwrap();
        assert!(corrupted.restore_error);
        assert_eq!(corrupted.prefs, Preferences::default());
        assert_eq!(std::fs::read(path).unwrap(), b"corrupt");
    }
    #[test]
    fn failed_save_does_not_publish_preferences() {
        let mut store = Store::default();
        assert!(
            execute(
                &mut store,
                Command::Set {
                    preferences: Preferences {
                        enabled: true,
                        ..Preferences::default()
                    }
                }
            )
            .is_err()
        );
        assert!(!store.prefs.enabled);
    }
}
