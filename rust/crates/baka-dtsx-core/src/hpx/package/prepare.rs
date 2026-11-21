use super::*;
use crate::hpx::{
    aeq::{AeqProcessor, AeqProfile},
    device::{DeviceControls, DeviceProcessor, DeviceProfile},
    geq::{GeqProcessor, GeqProfile},
    headphone::HeadphoneProcessor,
    headphone::spatial::{SpatialMode, SpatialPreset, SpatialProfiles},
    loudness::{LoudnessProcessor, LoudnessProfile},
    mbhl::{MbhlProcessor, MbhlProfile, peak::PeakProfile},
    room::{RoomControls, RoomProcessor, RoomProfile},
};
pub(super) fn processor(
    layout: OutputLayout,
    sections: &[Option<&[u8]>; 10],
) -> Result<SpatialProcessor, Error> {
    let room = RoomProfile::from_bytes(sections[0].ok_or(Error::Profile)?)?;
    let controls = RoomControls::from_q30(words(sections[1].ok_or(Error::Profile)?)?)?;
    let aeq = AeqProfile::from_bytes(sections[2].ok_or(Error::Profile)?)?;
    let mbhl = MbhlProfile::from_bytes(sections[3].ok_or(Error::Profile)?)?;
    if room.sample_rate() != 48000 || aeq.sample_rate() != 48000 || mbhl.sample_rate() != 48000 {
        return Err(Error::Profile);
    }
    let dynamics = dynamics(mbhl.clone(), sections[7])?;
    let device = device(sections, 48000)?;
    let inner = HeadphoneProcessor::with_mbhl(
        RoomProcessor::new(room.clone(), layout, controls)?,
        device,
        AeqProcessor::new(aeq.clone()),
        dynamics,
    );
    let inner = finish(inner, sections)?;
    SpatialProcessor::new(
        inner,
        SpatialProfiles::default_only(
            vec![room],
            SpatialPreset {
                room_index: 0,
                room_controls: controls,
                aeq,
                mbhl,
            },
        )?,
        SpatialMode::Default,
    )
}
pub(super) fn dynamics(profile: MbhlProfile, peak: Option<&[u8]>) -> Result<MbhlProcessor, Error> {
    let mut dynamics = MbhlProcessor::new(profile);
    if let Some(raw) = peak {
        dynamics = dynamics.with_peak(PeakProfile::from_bytes(raw)?)?;
    }
    Ok(dynamics)
}
pub(super) fn device(
    sections: &[Option<&[u8]>],
    rate: u32,
) -> Result<Option<DeviceProcessor>, Error> {
    match (sections[5], sections[6]) {
        (Some(profile), Some(controls)) => {
            let profile = DeviceProfile::from_bytes(profile)?;
            if profile.sample_rate() != rate {
                return Err(Error::Profile);
            }
            Ok(Some(DeviceProcessor::new(
                profile,
                DeviceControls::from_q30(words(controls)?)?,
            )))
        }
        (None, None) => Ok(None),
        _ => Err(Error::Profile),
    }
}
pub(super) fn finish(
    inner: HeadphoneProcessor,
    sections: &[Option<&[u8]>],
) -> Result<HeadphoneProcessor, Error> {
    let mut inner = inner.with_loudness(LoudnessProcessor::new(LoudnessProfile::from_bytes(
        sections[4].ok_or(Error::Profile)?,
    )?))?;
    if let Some(raw) = sections[8] {
        inner = inner.with_geq(GeqProcessor::new(GeqProfile::from_bytes(raw)?))?;
    }
    if let Some(raw) = sections[9] {
        inner.set_balance(words::<1>(raw)?[0] as i32)?;
    }
    Ok(inner)
}
fn words<const N: usize>(raw: &[u8]) -> Result<[u32; N], Error> {
    if raw.len() != N * 4 {
        return Err(Error::Profile);
    }
    Ok(std::array::from_fn(|i| word(raw, i * 4)))
}
