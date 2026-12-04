//! Compressed AC-4 packets to bounded interleaved f32 PCM. No platform I/O.
use baka_ac4_core::Ac4Decoder;

pub const MAX_PACKET: usize = 1024 * 1024;
pub const MAX_PCM: usize = 2048 * 12 * 4;

pub struct PcmDecoder {
    decoder: Ac4Decoder,
    planes: Vec<Vec<f32>>,
    pub rate: u32,
    pub channels: usize,
    pub channel_mask: u64,
}

impl PcmDecoder {
    pub fn new() -> Result<Self, String> {
        Ok(Self {
            decoder: crate::new_ac4_playback_decoder().map_err(|e| e.to_string())?,
            planes: Vec::new(),
            rate: 0,
            channels: 0,
            channel_mask: 0,
        })
    }

    pub fn decode(
        &mut self,
        packet: &[u8],
        output: &mut [u8],
        reset: bool,
    ) -> Result<usize, String> {
        if packet.len() > MAX_PACKET || output.len() < MAX_PCM {
            return Err("Invalid AC-4 input/output buffer size".into());
        }
        if reset {
            // Core 0.2 clears QMF, overlap and object/render history while
            // preserving the explicit A-JOC speaker-render configuration.
            self.reset();
        }
        let Some(frame) = self
            .decoder
            .decode_frame_into(packet, &mut self.planes)
            .map_err(|e| e.to_string())?
        else {
            return Ok(0);
        };
        let channels = frame.channel_mask.count_ones() as usize;
        let size = frame
            .nb_samples
            .checked_mul(channels)
            .and_then(|n| n.checked_mul(4))
            .filter(|n| *n <= MAX_PCM)
            .ok_or("Unsupported AC-4 PCM frame size")?;
        if channels == 0 || channels > 12 || frame.sample_rate == 0 {
            return Err("Invalid AC-4 output layout".into());
        }
        if self.rate != 0
            && (self.rate != frame.sample_rate || self.channel_mask != frame.channel_mask)
        {
            return Err("AC-4 output layout changed within a stream".into());
        }
        self.rate = frame.sample_rate;
        self.channels = channels;
        self.channel_mask = frame.channel_mask;
        for (sample, output_frame) in output[..size].chunks_exact_mut(channels * 4).enumerate() {
            for (bytes, plane) in output_frame
                .as_chunks_mut::<4>()
                .0
                .iter_mut()
                .zip(&self.planes)
            {
                let value = plane[sample];
                if !value.is_finite() {
                    return Err("Non-finite AC-4 PCM sample".into());
                }
                bytes.copy_from_slice(&value.to_le_bytes());
            }
        }
        Ok(size)
    }

    pub fn reset(&mut self) {
        self.decoder.flush();
        self.rate = 0;
        self.channels = 0;
        self.channel_mask = 0;
    }

    pub fn android_channel_mask(&self) -> Result<u32, String> {
        // The standard WAVE speaker bits map to Android output bits shifted by
        // two. Reject unassigned/extended masks instead of guessing by count.
        if self.channel_mask == 0 || self.channel_mask & !0x3ffff != 0 {
            return Err("Unsupported AC-4 speaker mask".into());
        }
        Ok((self.channel_mask as u32) << 2)
    }
}
