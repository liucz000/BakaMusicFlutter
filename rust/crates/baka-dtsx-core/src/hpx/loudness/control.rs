//! Typed runtime controls. Preset tuning remains caller-owned model data.
use super::Error;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LoudnessPreset {
    pub freeze_tenths: u32,
    pub attack: u32,
    pub release: u32,
    pub compressor_threshold_db: u32,
    pub compressor_ratio_q15: u32,
    pub quiet_db: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoudnessUpdate {
    Enabled(bool),
    ProcessDiscard(bool),
    HighLatency(bool),
    /// Internal LC target. The 96 kHz APP public target has separate headroom.
    TargetDb(i32),
    RatioQ15(u32),
    MaxGainDb(u32),
    UpperDb(u32),
    LowerDb(i32),
    FreezeTenths(u32),
    QuietDb(i32),
    Attack(u32),
    Release(u32),
    CompressorThresholdDb(u32),
    CompressorRatioQ15(u32),
    ShapingQ15(u32),
    LimiterCeilingDb(i32),
    LimiterEnabled(bool),
    NoiseEnabled(bool),
    NoiseSensitivities([u32; 3]),
    Preset(LoudnessPreset),
}
impl LoudnessUpdate {
    pub fn validate(self) -> Result<(), Error> {
        use LoudnessUpdate::*;
        let valid = match self {
            Enabled(_) | ProcessDiscard(_) | HighLatency(_) | LimiterEnabled(_)
            | NoiseEnabled(_) => true,
            TargetDb(v) => (-40..=0).contains(&v),
            RatioQ15(v) | CompressorRatioQ15(v) | ShapingQ15(v) => v <= 32767,
            MaxGainDb(v) => v <= 40,
            UpperDb(v) => v <= 20,
            LowerDb(v) | LimiterCeilingDb(v) => (-20..=0).contains(&v),
            FreezeTenths(v) => v <= 100,
            QuietDb(v) => (-80..=-20).contains(&v),
            Attack(v) => (30..=120).contains(&v),
            Release(v) => (100..=6000).contains(&v),
            CompressorThresholdDb(v) => v <= 16,
            NoiseSensitivities(v) => v.iter().all(|&v| v <= 100),
            Preset(p) => [
                FreezeTenths(p.freeze_tenths),
                Attack(p.attack),
                Release(p.release),
                CompressorThresholdDb(p.compressor_threshold_db),
                CompressorRatioQ15(p.compressor_ratio_q15),
                QuietDb(p.quiet_db),
            ]
            .into_iter()
            .all(|v| v.validate().is_ok()),
        };
        if valid { Ok(()) } else { Err(Error::Profile) }
    }
    /// Action 0..19 followed by six words, with unused words zero.
    pub fn from_words(w: [u32; 7]) -> Result<Self, Error> {
        use LoudnessUpdate::*;
        let boolean = |v| {
            if v <= 1 {
                Ok(v != 0)
            } else {
                Err(Error::Profile)
            }
        };
        let (update, used) = match w[0] {
            0 => (Enabled(boolean(w[1])?), 1),
            1 => (ProcessDiscard(boolean(w[1])?), 1),
            2 => (HighLatency(boolean(w[1])?), 1),
            3 => (TargetDb(w[1] as i32), 1),
            4 => (RatioQ15(w[1]), 1),
            5 => (MaxGainDb(w[1]), 1),
            6 => (UpperDb(w[1]), 1),
            7 => (LowerDb(w[1] as i32), 1),
            8 => (FreezeTenths(w[1]), 1),
            9 => (QuietDb(w[1] as i32), 1),
            10 => (Attack(w[1]), 1),
            11 => (Release(w[1]), 1),
            12 => (CompressorThresholdDb(w[1]), 1),
            13 => (CompressorRatioQ15(w[1]), 1),
            14 => (ShapingQ15(w[1]), 1),
            15 => (LimiterCeilingDb(w[1] as i32), 1),
            16 => (LimiterEnabled(boolean(w[1])?), 1),
            17 => (NoiseEnabled(boolean(w[1])?), 1),
            18 => (NoiseSensitivities(w[1..4].try_into().unwrap()), 3),
            19 => (
                Preset(LoudnessPreset {
                    freeze_tenths: w[1],
                    attack: w[2],
                    release: w[3],
                    compressor_threshold_db: w[4],
                    compressor_ratio_q15: w[5],
                    quiet_db: w[6] as i32,
                }),
                6,
            ),
            _ => return Err(Error::Profile),
        };
        if w[used + 1..].iter().any(|&v| v != 0) {
            return Err(Error::Profile);
        }
        update.validate()?;
        Ok(update)
    }
}
