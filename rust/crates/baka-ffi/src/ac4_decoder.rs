//! Compressed AC-4 packets to bounded interleaved f32 PCM. No platform I/O.
use baka_ac4_core::Ac4Decoder;

pub(crate) const MAX_PACKET: usize = 1024 * 1024;
pub(crate) const MAX_PCM: usize = 2048 * 12 * 4;

pub(crate) struct PcmDecoder {
    decoder: Ac4Decoder,
    planes: Vec<Vec<f32>>,
    pub(crate) rate: u32,
    pub(crate) channels: usize,
    pub(crate) channel_mask: u64,
}

impl PcmDecoder {
    pub(crate) fn new() -> Result<Self, String> {
        Ok(Self {
            decoder: Ac4Decoder::new().map_err(|e| e.to_string())?,
            planes: Vec::new(),
            rate: 0,
            channels: 0,
            channel_mask: 0,
        })
    }

    pub(crate) fn decode(
        &mut self,
        packet: &[u8],
        output: &mut [u8],
        reset: bool,
    ) -> Result<usize, String> {
        if packet.len() > MAX_PACKET || output.len() < MAX_PCM {
            return Err("Invalid AC-4 input/output buffer size".into());
        }
        if reset {
            // flush() only marks the stream unsynchronized. Rebuild all mutable
            // history to keep seeks and source changes isolated.
            self.decoder = Ac4Decoder::new().map_err(|e| e.to_string())?;
            self.rate = 0;
            self.channels = 0;
            self.channel_mask = 0;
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
        for sample in 0..frame.nb_samples {
            for channel in 0..channels {
                let value = self.planes[channel][sample];
                if !value.is_finite() {
                    return Err("Non-finite AC-4 PCM sample".into());
                }
                let offset = (sample * channels + channel) * 4;
                output[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
            }
        }
        Ok(size)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packets() -> Vec<&'static [u8]> {
        let mut source =
            &include_bytes!("../../baka-ac4-core/tests/fixtures/p83_iframe_plus5.ac4")[..];
        let mut packets = Vec::new();
        while source.len() >= 4 {
            let short = u16::from_be_bytes([source[2], source[3]]) as usize;
            let mut size = if short == 0xffff {
                7 + u32::from_be_bytes([0, source[4], source[5], source[6]]) as usize
            } else {
                short + 4
            };
            if source[1] == 0x41 {
                size += 2;
            }
            packets.push(&source[..size]);
            source = &source[size..];
        }
        packets
    }

    #[test]
    fn interleaving_preserves_core_samples_and_reset_isolates_history() {
        // Unoptimized upstream frame parsing has large temporary stack frames;
        // match its own debug fuzz harness. Android ships optimized native code.
        std::thread::Builder::new()
            .stack_size(64 * 1024 * 1024)
            .spawn(check_interleaving)
            .unwrap()
            .join()
            .unwrap();
    }

    fn check_interleaving() {
        let packets = packets();
        let mut core = Ac4Decoder::new().unwrap();
        let mut adapter = PcmDecoder::new().unwrap();
        let mut output = vec![0; MAX_PCM];
        let mut first = Vec::new();
        for (index, packet) in packets.iter().enumerate() {
            let reference = core.decode_frame(packet).unwrap().unwrap();
            let count = adapter.decode(packet, &mut output, false).unwrap();
            let expected: Vec<_> = (0..reference.nb_samples)
                .flat_map(|s| {
                    reference
                        .data
                        .iter()
                        .flat_map(move |ch| ch[s].to_le_bytes())
                })
                .collect();
            assert_eq!(output[..count], expected);
            assert_eq!(adapter.rate, reference.sample_rate);
            if index == 0 {
                first = expected;
            }
        }
        let count = adapter.decode(packets[0], &mut output, true).unwrap();
        assert_eq!(output[..count], first);
        assert!(
            adapter
                .decode(&[0; MAX_PACKET + 1], &mut output, false)
                .is_err()
        );
        assert!(adapter.decode(packets[0], &mut [0; 1], false).is_err());
    }
}
