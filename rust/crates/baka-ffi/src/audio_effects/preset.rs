use super::*;
#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Preset {
    pub id: String,
    pub name: String,
    pub category: String,
    pub preamp_db: f64,
    pub postamp_db: f64,
    pub bands: Vec<Band>,
}
impl Preset {
    pub fn validate(&self) -> Result<(), String> {
        if self.name.trim().is_empty()
            || self.name.chars().count() > 160
            || self.id.len() > 200
            || !["builtin", "autoeq", "imported"].contains(&self.category.as_str())
        {
            return Err("audio_effects_invalid_preset".into());
        }
        let mut p = Preferences::default();
        self.apply(&mut p);
        p.validate()
    }
    pub fn apply(&self, p: &mut Preferences) {
        p.equalizer_enabled = true;
        p.preamp_db = self.preamp_db;
        p.postamp_db = self.postamp_db;
        p.bands = self.bands.clone();
        p.preset_name = self.name.clone()
    }
}
pub(super) fn builtins() -> Vec<Preset> {
    let mut profiles: Vec<Preset> = serde_json::from_str(include_str!("assets/autoeq.json"))
        .expect("validated bundled profiles");
    profiles.extend(originals());
    profiles
}
fn originals() -> Vec<Preset> {
    serde_json::from_str(include_str!("assets/builtin.json")).expect("validated bundled presets")
}
pub(super) fn parse(name: &str, text: &str) -> Result<Preset, String> {
    if text.len() > 65536 || name.trim().is_empty() || name.chars().count() > 160 {
        return Err("audio_effects_invalid_import".into());
    }
    if text.trim_start().starts_with('{') {
        let mut p: Preset =
            serde_json::from_str(text).map_err(|_| "audio_effects_invalid_import")?;
        p.validate()?;
        p.name = name.into();
        p.category = "imported".into();
        return Ok(p);
    }
    let mut p = Preset {
        id: String::new(),
        name: name.into(),
        category: "imported".into(),
        preamp_db: 0.,
        postamp_db: 0.,
        bands: vec![],
    };
    let mut preamp = false;
    for line in text
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
    {
        let t: Vec<_> = line.split_whitespace().collect();
        let invalid = || "audio_effects_invalid_import".to_string();
        if t.first() == Some(&"Preamp:") {
            if preamp || t.len() != 3 || t[2] != "dB" {
                return Err(invalid());
            }
            p.preamp_db = t[1].parse().map_err(|_| invalid())?;
            preamp = true;
            continue;
        }
        if t.len() < 9
            || t[0] != "Filter"
            || !t[1].ends_with(':')
            || t[1][..t[1].len() - 1].parse::<u32>().is_err()
            || !["ON", "OFF"].contains(&t[2])
            || t[4] != "Fc"
            || t[6] != "Hz"
        {
            return Err(invalid());
        }
        let kind = match t[3] {
            "PK" => Filter::Peaking,
            "LSC" | "LS" => Filter::LowShelf,
            "HSC" | "HS" => Filter::HighShelf,
            "LP" => Filter::LowPass,
            "HP" => Filter::HighPass,
            _ => return Err(invalid()),
        };
        let mut gain = 0.;
        let q;
        if t.len() == 12 && t[7] == "Gain" && t[9] == "dB" && t[10] == "Q" {
            gain = t[8].parse().map_err(|_| invalid())?;
            q = t[11].parse().map_err(|_| invalid())?
        } else if t.len() == 9 && t[7] == "Q" {
            q = t[8].parse().map_err(|_| invalid())?
        } else {
            return Err(invalid());
        }
        p.bands.push(Band {
            r#type: kind,
            frequency_hz: t[5].parse().map_err(|_| invalid())?,
            gain_db: gain,
            q,
            enabled: t[2] == "ON",
        });
        if p.bands.len() > 16 {
            return Err(invalid());
        }
    }
    p.validate()?;
    Ok(p)
}
pub(super) fn export(p: &Preferences, format: &str) -> Result<String, String> {
    match format {
        "json" => serde_json::to_string_pretty(&Preset {
            id: "export".into(),
            name: if p.preset_name.is_empty() {
                "Custom".into()
            } else {
                p.preset_name.clone()
            },
            category: "imported".into(),
            preamp_db: p.preamp_db,
            postamp_db: p.postamp_db,
            bands: p.bands.clone(),
        })
        .map_err(|_| "audio_effects_export_failed".into()),
        "autoeq" => {
            if p.postamp_db != 0. {
                return Err("audio_effects_autoeq_postamp_unsupported".into());
            }
            let mut s = format!("Preamp: {} dB\n", p.preamp_db);
            for (i, b) in p.bands.iter().enumerate() {
                s.push_str(&format!(
                    "Filter {}: {} {} Fc {} Hz Gain {} dB Q {}\n",
                    i + 1,
                    if b.enabled { "ON" } else { "OFF" },
                    match b.r#type {
                        Filter::Peaking => "PK",
                        Filter::LowShelf => "LSC",
                        Filter::HighShelf => "HSC",
                        Filter::LowPass => "LP",
                        Filter::HighPass => "HP",
                    },
                    b.frequency_hz,
                    b.gain_db,
                    b.q
                ))
            }
            Ok(s)
        }
        _ => Err("audio_effects_invalid_export_format".into()),
    }
}
