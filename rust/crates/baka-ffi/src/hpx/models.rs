use super::{Headphones, Mode, Preferences};
use baka_dtsx_core::{
    OutputLayout,
    hpx::{
        device::{DeviceControls, DeviceProfile},
        headphone::spatial::SpatialProcessor,
        package::{Package, catalog::Catalog, selection::Selection},
    },
};
use std::sync::{LazyLock, OnceLock};

struct Assets {
    package: &'static [u8],
    choices: [&'static [u8]; 4],
}
macro_rules! native {
    ($rate:literal, $ch:literal) => {
        Assets {
            package: include_bytes!(concat!("assets/", $rate, "-", $ch, ".hpx")),
            choices: [include_bytes!(concat!("assets/", $rate, "-", $ch, "-Default.selection")); 4],
        }
    };
}
macro_rules! stereo {
    ($rate:literal) => {
        Assets {
            package: include_bytes!(concat!("assets/", $rate, "-2.hpx")),
            choices: [
                include_bytes!(concat!("assets/", $rate, "-2-Default.selection")),
                include_bytes!(concat!("assets/", $rate, "-2-Front.selection")),
                include_bytes!(concat!("assets/", $rate, "-2-Wide.selection")),
                include_bytes!(concat!("assets/", $rate, "-2-Upmix.selection")),
            ],
        }
    };
}
static ASSETS: [Assets; 12] = [
    stereo!("44100"),
    native!("44100", "6"),
    native!("44100", "8"),
    native!("44100", "10"),
    stereo!("48000"),
    native!("48000", "6"),
    native!("48000", "8"),
    native!("48000", "10"),
    stereo!("96000"),
    native!("96000", "6"),
    native!("96000", "8"),
    native!("96000", "10"),
];
static PACKAGES: LazyLock<[OnceLock<Result<Package, String>>; 12]> =
    LazyLock::new(|| std::array::from_fn(|_| OnceLock::new()));

#[cfg(target_os = "android")]
pub(super) fn supported(rate: u32, channels: usize) -> bool {
    matches!(rate, 44100 | 48000 | 96000) && matches!(channels, 1 | 2 | 6 | 8 | 10)
}
pub(super) fn prepare(
    rate: u32,
    channels: usize,
    prefs: Preferences,
) -> Result<SpatialProcessor, String> {
    let r = match rate {
        44100 => 0,
        48000 => 1,
        96000 => 2,
        _ => return Err("hpx_unsupported_rate".into()),
    };
    let (c, layout) = match channels {
        1 | 2 => (0, OutputLayout::Stereo),
        6 => (1, OutputLayout::Surround51),
        8 => (2, OutputLayout::Surround71),
        10 => (3, OutputLayout::Surround514),
        _ => return Err("hpx_unsupported_channels".into()),
    };
    let index = r * 4 + c;
    let package = PACKAGES[index]
        .get_or_init(|| {
            Package::from_bytes(ASSETS[index].package).map_err(|_| "hpx_model_unavailable".into())
        })
        .as_ref()
        .map_err(Clone::clone)?;
    // Stereo presets do not invent unsupported native multichannel modes.
    let mode = if c != 0 {
        0
    } else {
        match prefs.mode {
            Mode::Default => 0,
            Mode::Front => 1,
            Mode::Wide => 2,
            Mode::Upmix => 3,
        }
    };
    let choice =
        Selection::from_bytes(ASSETS[index].choices[mode]).map_err(|_| "hpx_model_unavailable")?;
    let mut catalog = Catalog::default();
    catalog
        .insert(1, package.clone())
        .map_err(|_| "hpx_model_unavailable")?;
    let mut processor = choice
        .prepare(&catalog)
        .map_err(|_| "hpx_model_unavailable")?;
    if processor.sample_rate() != rate || processor.input_layout() != layout {
        return Err("hpx_model_unavailable".into());
    }
    let profile: &[u8] = match (rate == 44100, prefs.headphones) {
        (true, Headphones::Earbuds) => include_bytes!("assets/earbuds-44100.profile"),
        (true, Headphones::OnEar) => include_bytes!("assets/onear-44100.profile"),
        (true, Headphones::OverEar) => include_bytes!("assets/overear-44100.profile"),
        (false, Headphones::Earbuds) => include_bytes!("assets/earbuds-48000.profile"),
        (false, Headphones::OnEar) => include_bytes!("assets/onear-48000.profile"),
        (false, Headphones::OverEar) => include_bytes!("assets/overear-48000.profile"),
    };
    processor
        .set_device_profile(
            DeviceProfile::from_bytes(profile).map_err(|_| "hpx_model_unavailable")?,
        )
        .map_err(|_| "hpx_model_unavailable")?;
    processor
        .set_device_controls(
            DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30])
                .map_err(|_| "hpx_model_unavailable")?,
        )
        .map_err(|_| "hpx_model_unavailable")?;
    Ok(processor)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn every_correction_profile_prepares_at_each_output_rate() {
        for rate in [44100, 48000, 96000] {
            for headphones in [Headphones::Earbuds, Headphones::OnEar, Headphones::OverEar] {
                prepare(
                    rate,
                    2,
                    Preferences {
                        headphones,
                        ..Preferences::default()
                    },
                )
                .unwrap();
            }
        }
    }
}
