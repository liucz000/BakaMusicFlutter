use super::*;
use crate::hpx::{
    MAX_IR_FRAMES,
    aeq::{AeqProcessor, AeqProfile},
    headphone::{
        HeadphoneProcessor,
        rate96::{Headphone96Processor, Sampling96},
        spatial::{SpatialPreset, SpatialProfiles},
    },
    mbhl::MbhlProfile,
    resample::{ResampleProfile, multirate::MultiRateProfile},
    room::{RoomControls, RoomProcessor, RoomProfile},
    upmix::{UpmixProcessor, UpmixProfile},
};

/// Ordered Default/Front/Wide/Upmix, or one native Default preset.
/// Room indices retain model identity even when coefficients happen to match.
pub struct PresetData<'a> {
    pub room_index: usize,
    pub room_controls: [u32; 12],
    pub aeq: &'a [u8],
    pub mbhl: &'a [u8],
}
pub fn encode_bank(
    rooms: &[&[u8]],
    presets: &[PresetData<'_>],
    capacity: usize,
) -> Result<Vec<u8>, Error> {
    if !(1..=16).contains(&rooms.len())
        || !matches!(presets.len(), 1 | 4)
        || !(2..=MAX_IR_FRAMES).contains(&capacity)
    {
        return Err(Error::Profile);
    }
    let mut raw = b"BHPXSB01".to_vec();
    for value in [rooms.len(), presets.len(), capacity] {
        extend(&mut raw, &(value as u32).to_le_bytes())?;
    }
    for room in rooms {
        blob(&mut raw, room)?;
    }
    for preset in presets {
        extend(
            &mut raw,
            &u32::try_from(preset.room_index)
                .map_err(|_| Error::Profile)?
                .to_le_bytes(),
        )?;
        for word in preset.room_controls {
            extend(&mut raw, &word.to_le_bytes())?;
        }
        blob(&mut raw, preset.aeq)?;
        blob(&mut raw, preset.mbhl)?;
    }
    Bank::parse(&raw)?;
    Ok(raw)
}
fn blob(raw: &mut Vec<u8>, value: &[u8]) -> Result<(), Error> {
    extend(
        raw,
        &u32::try_from(value.len())
            .map_err(|_| Error::Profile)?
            .to_le_bytes(),
    )?;
    extend(raw, value)
}
struct Bank {
    rooms: Vec<RoomProfile>,
    presets: Vec<SpatialPreset>,
    capacity: usize,
}
impl Bank {
    fn parse(raw: &[u8]) -> Result<Self, Error> {
        if raw.len() < 20 || raw.len() > MAX_SPATIAL_PACKAGE_BYTES || &raw[..8] != b"BHPXSB01" {
            return Err(Error::Profile);
        }
        let rooms = word(raw, 8) as usize;
        let presets = word(raw, 12) as usize;
        let capacity = word(raw, 16) as usize;
        if !(1..=16).contains(&rooms)
            || !matches!(presets, 1 | 4)
            || !(2..=MAX_IR_FRAMES).contains(&capacity)
        {
            return Err(Error::Profile);
        }
        let mut cursor = 20;
        let mut models = Vec::with_capacity(rooms);
        for _ in 0..rooms {
            models.push(RoomProfile::from_bytes(component(raw, &mut cursor)?)?);
        }
        let mut entries = Vec::with_capacity(presets);
        for _ in 0..presets {
            let header = take(raw, &mut cursor, 52)?;
            let index = word(header, 0) as usize;
            if index >= rooms {
                return Err(Error::Profile);
            }
            let controls = std::array::from_fn(|i| word(header, 4 + i * 4));
            entries.push(SpatialPreset {
                room_index: index,
                room_controls: RoomControls::from_q30(controls)?,
                aeq: AeqProfile::from_bytes(component(raw, &mut cursor)?)?,
                mbhl: MbhlProfile::from_bytes(component(raw, &mut cursor)?)?,
            });
        }
        if cursor != raw.len() {
            return Err(Error::Profile);
        }
        Ok(Self {
            rooms: models,
            presets: entries,
            capacity,
        })
    }
}
fn component<'a>(raw: &'a [u8], cursor: &mut usize) -> Result<&'a [u8], Error> {
    let header = take(raw, cursor, 4)?;
    take(raw, cursor, word(header, 0) as usize)
}
pub(super) fn processor(
    rate: u32,
    layout: OutputLayout,
    sections: &[Option<&[u8]>; 13],
) -> Result<SpatialProcessor, Error> {
    let bank = Bank::parse(sections[11].ok_or(Error::Profile)?)?;
    let stereo = layout == OutputLayout::Stereo;
    if bank.presets.len() != if stereo { 4 } else { 1 }
        || sections[10].is_some() != stereo
        || sections[12].is_some() != (rate == 96000)
    {
        return Err(Error::Profile);
    }
    let low = rate.min(48000);
    if bank.rooms.iter().any(|r| r.sample_rate() != low)
        || bank
            .presets
            .iter()
            .any(|p| p.aeq.sample_rate() != low || p.mbhl.sample_rate() != rate)
    {
        return Err(Error::Profile);
    }
    // Validate every declared model, including unselected and unreferenced ones.
    for room in &bank.rooms {
        RoomProcessor::with_capacity(
            room.clone(),
            if stereo { OutputLayout::Stereo } else { layout },
            bank.presets[0].room_controls,
            bank.capacity,
        )?;
    }
    let first = &bank.presets[0];
    let mut inner = HeadphoneProcessor::with_mbhl(
        RoomProcessor::with_capacity(
            bank.rooms[first.room_index].clone(),
            layout,
            first.room_controls,
            bank.capacity,
        )?,
        prepare::device(sections, low)?,
        AeqProcessor::new(first.aeq.clone()),
        prepare::dynamics(first.mbhl.clone(), sections[7])?,
    );
    if let Some(raw) = sections[10] {
        inner = inner.with_stereo_upmix(UpmixProcessor::new(UpmixProfile::from_bytes(raw)?))?;
    }
    inner = prepare::finish(inner, sections)?;
    let gain = first.room_controls.overall_gain_q30();
    let profiles = if stereo {
        SpatialProfiles::new(
            bank.rooms,
            bank.presets.try_into().map_err(|_| Error::Profile)?,
        )?
    } else {
        SpatialProfiles::default_only(bank.rooms, bank.presets.into_iter().next().unwrap())?
    };
    if rate == 96000 {
        let raw = sections[12].unwrap();
        let sampling = if stereo {
            Sampling96::CompensatedMultiRate {
                profile: MultiRateProfile::from_bytes(raw)?,
                hpx_gain_q30: gain,
            }
        } else {
            Sampling96::Independent(ResampleProfile::from_bytes(raw)?)
        };
        SpatialProcessor::new96(
            Headphone96Processor::new(inner, sampling)?,
            profiles,
            SpatialMode::Default,
        )
    } else {
        SpatialProcessor::new(inner, profiles, SpatialMode::Default)
    }
}
