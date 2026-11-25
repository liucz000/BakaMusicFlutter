//! Bounded PCM adaptation and latency-compensated stereo presentation.
use super::{Preferences, models};
use baka_dtsx_core::hpx::headphone::spatial::SpatialRenderer;

#[path = "pcm_input.rs"]
mod input;
pub(super) use input::sample_bytes;

pub(super) struct Session {
    renderer: SpatialRenderer,
    channels: usize,
    encoding: i32,
    input: Vec<f32>,
    output: Box<[f32; 2048]>,
    skip: usize,
    input_frames: u64,
    output_frames: u64,
    finished: bool,
}
impl Session {
    pub(super) fn new(
        rate: u32,
        channels: usize,
        encoding: i32,
        prefs: Preferences,
    ) -> Result<Self, String> {
        sample_bytes(encoding).ok_or("hpx_unsupported_encoding")?;
        let renderer = SpatialRenderer::new(models::prepare(rate, channels, prefs)?);
        let skip = renderer.latency_frames();
        Ok(Self {
            renderer,
            channels,
            encoding,
            input: vec![0.; 1024 * channels.max(2)],
            output: Box::new([0.; 2048]),
            skip,
            input_frames: 0,
            output_frames: 0,
            finished: false,
        })
    }
    pub(super) fn process(&mut self, input: &[u8], out: &mut [u8]) -> Result<usize, String> {
        let bytes = sample_bytes(self.encoding).ok_or("hpx_unsupported_encoding")?;
        let align = bytes * self.channels;
        let frames = input.len() / align;
        if self.finished
            || frames == 0
            || frames > 1024
            || !input.len().is_multiple_of(align)
            || out.len() < frames * 8
        {
            return Err("hpx_invalid_buffer".into());
        }
        let channels = self.channels.max(2);
        input::normalize(input, &mut self.input, self.channels, self.encoding)?;
        self.input_frames += frames as u64;
        self.renderer
            .process_into(
                &self.input[..frames * channels],
                &mut self.output[..frames * 2],
            )
            .map_err(|_| "hpx_processing_failed")?;
        Ok(self.publish(frames, out))
    }
    fn publish(&mut self, frames: usize, out: &mut [u8]) -> usize {
        let skip = self.skip.min(frames);
        self.skip -= skip;
        let frames = (frames - skip).min((self.input_frames - self.output_frames) as usize);
        for (sample, bytes) in self.output[skip * 2..(skip + frames) * 2]
            .iter()
            .zip(out.chunks_exact_mut(4))
        {
            bytes.copy_from_slice(&sample.to_le_bytes());
        }
        self.output_frames += frames as u64;
        frames * 8
    }
    pub(super) fn drain(&mut self, out: &mut [u8]) -> Result<usize, String> {
        if out.len() < 8192 {
            return Err("hpx_invalid_buffer".into());
        }
        if !self.finished {
            self.finished = true;
            self.renderer.finish();
        }
        while self.output_frames < self.input_frames {
            let frames = self
                .renderer
                .drain_into(&mut self.output[..])
                .map_err(|_| "hpx_processing_failed")?;
            if frames == 0 {
                return Err("hpx_truncated_output".into());
            }
            let size = self.publish(frames, out);
            if size > 0 {
                return Ok(size);
            }
        }
        Ok(0)
    }
}
#[cfg(test)]
mod tests {
    use super::input::sample;
    use super::*;
    use crate::hpx::{Headphones, Mode};

    fn render(rate: u32, channels: usize, mode: Mode, chunk: usize, frames: usize) -> Vec<u8> {
        let mut session = Session::new(
            rate,
            channels,
            4,
            Preferences {
                enabled: true,
                mode,
                headphones: Headphones::Earbuds,
            },
        )
        .unwrap();
        let input: Vec<u8> = (0..frames * channels)
            .flat_map(|i| {
                let v = if i < channels {
                    0.25
                } else {
                    ((i as f32) * 0.031).sin() * 0.1
                };
                v.to_le_bytes()
            })
            .collect();
        let mut output = vec![0; 8192];
        let mut all = Vec::new();
        for bytes in input.chunks(chunk * channels * 4) {
            let n = session.process(bytes, &mut output).unwrap();
            all.extend_from_slice(&output[..n]);
        }
        loop {
            let n = session.drain(&mut output).unwrap();
            if n == 0 {
                break;
            }
            all.extend_from_slice(&output[..n]);
        }
        assert_eq!(all.len(), frames * 8);
        assert!(
            all.chunks_exact(4)
                .all(|b| f32::from_le_bytes(b.try_into().unwrap()).is_finite())
        );
        all
    }
    #[test]
    fn ordinary_stereo_is_fragment_invariant_and_modes_change_sound() {
        let reference = render(48000, 2, Mode::Default, 1024, 5000);
        assert_eq!(reference, render(48000, 2, Mode::Default, 37, 5000));
        assert_ne!(reference, render(48000, 2, Mode::Wide, 1024, 5000));
        // Recreating a session after seek must not retain previous DSP history.
        assert_eq!(reference, render(48000, 2, Mode::Default, 1024, 5000));
    }
    #[test]
    fn all_banks_and_stereo_presets_preserve_short_track_duration() {
        for rate in [44100, 48000, 96000] {
            for channels in [1, 2, 6, 8, 10] {
                render(rate, channels, Mode::Default, 19, 53);
            }
            for mode in [Mode::Front, Mode::Wide, Mode::Upmix] {
                render(rate, 2, mode, 19, 53);
            }
        }
    }
    #[test]
    fn pcm_normalization_and_invalid_samples() {
        assert_eq!(sample(&[0, 128], 2), -1.);
        assert_eq!(sample(&[128, 0], 0x10000000), -1.);
        assert_eq!(sample(&[0, 0, 128], 21), -1.);
        assert_eq!(sample(&[128, 0, 0], 0x50000000), -1.);
        assert_eq!(sample(&[0, 0, 0, 128], 22), -1.);
        assert_eq!(sample(&[128, 0, 0, 0], 0x60000000), -1.);
        assert_eq!(sample(&[128], 3), 0.);
        let mut session = Session::new(48000, 2, 4, Preferences::default()).unwrap();
        let mut output = vec![0; 8192];
        assert!(session.process(&[0; 3], &mut output).is_err());
        let nan: Vec<_> = [f32::NAN, 0.]
            .into_iter()
            .flat_map(f32::to_le_bytes)
            .collect();
        assert!(session.process(&nan, &mut output).is_err());
        assert!(Session::new(192000, 2, 4, Preferences::default()).is_err());
        assert!(Session::new(48000, 3, 4, Preferences::default()).is_err());
    }
}
