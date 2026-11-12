use crate::{Error, Result};

/// Container declarations; these do not describe decoded PCM output.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DtsConfig {
    pub profile: u8,
    pub frame_duration_ticks: u32,
    pub max_payload_bytes: u32,
    pub presentations: u8,
    pub channel_mask: u32,
    pub base_rate_hz: u32,
    pub sample_rate_hz: u32,
    pub representation_type: u8,
    pub stream_index: u8,
    pub raw: [u8; 8],
}
impl DtsConfig {
    pub fn parse(data: &[u8]) -> Result<Self> {
        let raw: [u8; 8] = data
            .get(..8)
            .ok_or(Error::Invalid("short udts"))?
            .try_into()
            .unwrap();
        let profile = (raw[0] >> 2) + 2;
        if profile != 2 {
            return Err(Error::Unsupported("DTS UHD profile"));
        }
        let frame_duration_ticks = 512 << (raw[0] & 3);
        let payload_code = raw[1] >> 5;
        if payload_code == 7 {
            return Err(Error::Invalid("reserved udts payload code"));
        }
        let max_payload_bytes = 2048 << payload_code;
        let presentations = (raw[1] & 31) + 1;
        if presentations != 1 {
            return Err(Error::Unsupported("multiple presentations"));
        }
        let channel_mask = u32::from_be_bytes(raw[2..6].try_into().unwrap());
        if channel_mask == 0 {
            return Err(Error::Invalid("empty udts channel mask"));
        }
        let base_rate_hz = if raw[6] & 0x80 != 0 { 48000 } else { 44100 };
        let sample_rate_hz = base_rate_hz << ((raw[6] >> 5) & 3);
        let representation_type = (raw[6] >> 2) & 7;
        let stream_index = ((raw[6] & 3) << 1) | (raw[7] >> 7);
        if representation_type != 0 || stream_index != 0 {
            return Err(Error::Unsupported(
                "udts representation or auxiliary stream",
            ));
        }
        if raw[7] & 0x60 != 0 {
            return Err(Error::Unsupported("udts expansion or presentation tag"));
        }
        if raw[7] & 0x1f != 0 || data.len() != 8 {
            return Err(Error::Invalid("udts padding/length"));
        }
        Ok(Self {
            profile,
            frame_duration_ticks,
            max_payload_bytes,
            presentations,
            channel_mask,
            base_rate_hz,
            sample_rate_hz,
            representation_type,
            stream_index,
            raw,
        })
    }
}
