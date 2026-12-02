mod dsp;
#[cfg(target_os = "android")]
mod jni;
#[cfg(any(target_os = "android", test))]
mod pcm;
mod preset;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    io::{Read, Write},
    path::PathBuf,
    sync::{Arc, LazyLock, Mutex},
};
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Filter {
    Peaking,
    LowShelf,
    HighShelf,
    LowPass,
    HighPass,
}
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Band {
    pub r#type: Filter,
    pub frequency_hz: f64,
    pub gain_db: f64,
    pub q: f64,
    pub enabled: bool,
}
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Preferences {
    pub equalizer_enabled: bool,
    pub preamp_db: f64,
    pub postamp_db: f64,
    pub bands: Vec<Band>,
    pub preset_name: String,
    pub hall_enabled: bool,
    pub room_size: f64,
    pub wet_mix: f64,
    pub reverb_enabled: bool,
    pub compressor_enabled: bool,
    pub loudness_enabled: bool,
    pub target_lufs: i32,
}
impl Default for Preferences {
    fn default() -> Self {
        Self {
            equalizer_enabled: false,
            preamp_db: 0.,
            postamp_db: 0.,
            bands: [
                (Filter::LowShelf, 80., 0.71),
                (Filter::Peaking, 250., 1.),
                (Filter::Peaking, 1000., 1.),
                (Filter::Peaking, 4000., 1.),
                (Filter::HighShelf, 10000., 0.71),
            ]
            .into_iter()
            .map(|(kind, hz, q)| Band {
                r#type: kind,
                frequency_hz: hz,
                gain_db: 0.,
                q,
                enabled: true,
            })
            .collect(),
            preset_name: "Original".into(),
            hall_enabled: false,
            room_size: 0.9,
            wet_mix: 0.75,
            reverb_enabled: false,
            compressor_enabled: false,
            loudness_enabled: false,
            target_lufs: -16,
        }
    }
}
impl Preferences {
    #[cfg(any(target_os = "android", test))]
    pub fn enabled(&self) -> bool {
        self.equalizer_enabled
            || self.hall_enabled
            || self.reverb_enabled
            || self.compressor_enabled
            || self.loudness_enabled
    }
    fn validate(&self) -> Result<(), String> {
        let range = |v: f64, lo: f64, hi: f64| v.is_finite() && (lo..=hi).contains(&v);
        if !(1..=16).contains(&self.bands.len())
            || !range(self.preamp_db, -24., 24.)
            || !range(self.postamp_db, -24., 24.)
            || !range(self.room_size, 0.1, 0.95)
            || !range(self.wet_mix, 0., 1.)
            || ![-14, -16, -18].contains(&self.target_lufs)
            || self.preset_name.chars().count() > 160
            || self.bands.iter().any(|b| {
                !range(b.frequency_hz, 20., 20000.)
                    || !range(b.gain_db, -24., 24.)
                    || !range(b.q, 0.1, 20.)
            })
        {
            return Err("audio_effects_invalid_preferences".into());
        }
        Ok(())
    }
}
#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Saved {
    version: u32,
    preferences: Preferences,
    presets: Vec<preset::Preset>,
}
struct Store {
    directory: Option<PathBuf>,
    saved: Saved,
    restore_error: bool,
}
impl Default for Store {
    fn default() -> Self {
        Self {
            directory: None,
            saved: Saved {
                version: 1,
                preferences: Preferences::default(),
                presets: vec![],
            },
            restore_error: false,
        }
    }
}
static STORE: LazyLock<Mutex<Store>> = LazyLock::new(|| Mutex::new(Store::default()));
static ACTIVE: LazyLock<Mutex<Arc<Preferences>>> =
    LazyLock::new(|| Mutex::new(Arc::new(Preferences::default())));
#[cfg(target_os = "android")]
fn snapshot() -> Arc<Preferences> {
    ACTIVE.lock().unwrap_or_else(|e| e.into_inner()).clone()
}
#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", deny_unknown_fields)]
enum Command {
    Open {
        directory: PathBuf,
    },
    Get,
    Set {
        preferences: Preferences,
    },
    Presets,
    Import {
        name: String,
        text: String,
    },
    Export {
        format: String,
    },
    Response {
        #[serde(default, rename = "sampleRate")]
        sample_rate: Option<u32>,
    },
    SelectPreset {
        id: String,
    },
}
pub(super) fn command(value: Value) -> Result<Value, String> {
    let command = serde_json::from_value(value).map_err(|_| "audio_effects_invalid_command")?;
    let mut store = STORE.lock().map_err(|_| "audio_effects_unavailable")?;
    let result = execute(&mut store, command)?;
    *ACTIVE.lock().map_err(|_| "audio_effects_unavailable")? =
        Arc::new(store.saved.preferences.clone());
    Ok(result)
}
fn persist(store: &mut Store, saved: Saved) -> Result<(), String> {
    let dir = store.directory.as_ref().ok_or("audio_effects_not_open")?;
    let raw = serde_json::to_vec(&saved).map_err(|_| "audio_effects_save_failed")?;
    if raw.len() > 524288 {
        return Err("audio_effects_storage_limit".into());
    }
    let mut file = tempfile::NamedTempFile::new_in(dir).map_err(|_| "audio_effects_save_failed")?;
    file.write_all(&raw)
        .and_then(|_| file.as_file().sync_all())
        .map_err(|_| "audio_effects_save_failed")?;
    file.persist(dir.join("effects.json"))
        .map_err(|_| "audio_effects_save_failed")?;
    store.saved = saved;
    store.restore_error = false;
    Ok(())
}
fn catalog(store: &Store) -> Vec<preset::Preset> {
    let mut p = preset::builtins();
    p.extend(store.saved.presets.clone());
    p
}
fn execute(store: &mut Store, command: Command) -> Result<Value, String> {
    let mut extra = json!({});
    match command {
        Command::Open { directory } => {
            if !directory.is_absolute() {
                return Err("audio_effects_invalid_directory".into());
            }
            if store.directory.as_ref().is_some_and(|d| d != &directory) {
                return Err("audio_effects_already_open".into());
            }
            if store.directory.is_none() {
                std::fs::create_dir_all(&directory)
                    .map_err(|_| "audio_effects_storage_unavailable")?;
                match std::fs::File::open(directory.join("effects.json")) {
                    Ok(f) => {
                        let mut raw = vec![];
                        let loaded = f
                            .take(524289)
                            .read_to_end(&mut raw)
                            .ok()
                            .filter(|_| raw.len() <= 524288)
                            .and_then(|_| serde_json::from_slice::<Saved>(&raw).ok())
                            .filter(|s| {
                                s.version == 1
                                    && s.preferences.validate().is_ok()
                                    && s.presets.len() <= 128
                                    && s.presets.iter().all(|p| p.validate().is_ok())
                            });
                        if let Some(s) = loaded {
                            store.saved = s
                        } else {
                            store.restore_error = true
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                    Err(_) => return Err("audio_effects_storage_unavailable".into()),
                }
                store.directory = Some(directory)
            }
        }
        Command::Get => {}
        Command::Set { preferences } => {
            preferences.validate()?;
            let mut s = store.saved.clone();
            s.preferences = preferences;
            persist(store, s)?
        }
        Command::Presets => extra["presets"] = json!(catalog(store)),
        Command::Import { name, text } => {
            let mut p = preset::parse(&name, &text)?;
            let mut s = store.saved.clone();
            if let Some(existing) = s
                .presets
                .iter()
                .find(|existing| {
                    existing.name == p.name
                        && existing.preamp_db == p.preamp_db
                        && existing.postamp_db == p.postamp_db
                        && existing.bands == p.bands
                })
                .cloned()
            {
                existing.apply(&mut s.preferences);
            } else {
                if s.presets.len() >= 128 {
                    return Err("audio_effects_catalog_full".into());
                }
                p.id = format!("imported-{}", s.presets.len() + 1);
                p.apply(&mut s.preferences);
                s.presets.push(p);
            }
            persist(store, s)?;
            extra["presets"] = json!(catalog(store))
        }
        Command::Export { format } => {
            extra["text"] = json!(preset::export(&store.saved.preferences, &format)?)
        }
        Command::Response { sample_rate } => {
            let rate = sample_rate.unwrap_or(48000);
            if !(8000..=384000).contains(&rate) {
                return Err("audio_effects_unsupported_format".into());
            }
            extra["points"] = json!(dsp::response(&store.saved.preferences, rate));
            extra["sampleRate"] = json!(rate);
        }
        Command::SelectPreset { id } => {
            let p = catalog(store)
                .into_iter()
                .find(|p| p.id == id)
                .ok_or("audio_effects_preset_not_found")?;
            let mut s = store.saved.clone();
            p.apply(&mut s.preferences);
            persist(store, s)?
        }
    }
    extra["preferences"] = json!(store.saved.preferences);
    extra["restoreError"] = json!(store.restore_error);
    Ok(extra)
}
#[cfg(test)]
mod tests;
