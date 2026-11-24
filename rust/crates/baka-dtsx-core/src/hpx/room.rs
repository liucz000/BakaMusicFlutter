//! Complete fixed-block HPX room stage, before device EQ and app dynamics.
//! Models and controls are caller supplied; no vendor model is bundled.
use super::{
    BLOCK_FRAMES, Error, MAX_INPUT_FRAMES, MAX_IR_FRAMES, bounded,
    convolution::Convolution,
    reverb::{PROFILE_BYTES, ReverbProfile, RoomReverb},
};
use crate::OutputLayout;
use std::sync::Arc;

#[cfg(test)]
pub(in crate::hpx) mod tests;

const MAX_ROUTES: usize = 14;
const HEADER: usize = 44 + PROFILE_BYTES;
pub const MAX_ROOM_BYTES: usize = HEADER + MAX_ROUTES * 2 * (1 + MAX_IR_FRAMES) * 4;
const SPEAKER_BITS: [u32; 10] = [1, 2, 0, 5, 3, 4, 13, 15, 23, 24];
fn speaker_bits(layout: OutputLayout) -> &'static [u32] {
    if layout == OutputLayout::Surround71 {
        &[1, 2, 0, 5, 7, 8, 9, 10]
    } else {
        &SPEAKER_BITS[..layout.channels()]
    }
}
// The SDK's rounded downmix coefficient is intentionally not 1/sqrt(2).
#[allow(clippy::approx_constant)]
const BYPASS_SURROUND: f32 = 0.7071;

#[derive(Clone, Debug)]
pub struct RoomProfile {
    sample_rate: u32,
    mask: u32,
    taps: usize,
    virtual_center: bool,
    center_gain: f32,
    residual_gain: f32,
    focus: [f32; 3],
    reverb: Option<ReverbProfile>,
    dry: Vec<f32>,
    ir: Vec<f32>,
}
impl RoomProfile {
    /// BHPXRM01: u32le rate/mask/taps/flags, center/residual f32 gains,
    /// Focus a1/b0/b1, BHPRVB01, then per-route L/R dry gains and BRIR.
    /// Routes are ascending speaker bits. Flags: reverb=1, virtual center=2.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() < HEADER || bytes.len() > MAX_ROOM_BYTES || &bytes[..8] != b"BHPXRM01" {
            return Err(Error::Profile);
        }
        let word = |i| u32::from_le_bytes(bytes[i..i + 4].try_into().unwrap());
        let float = |i| f32::from_bits(word(i));
        let mask = word(12);
        let routes = mask.count_ones() as usize;
        let taps = word(16) as usize;
        let flags = word(20);
        if !matches!(word(8), 44100 | 48000)
            || !(2..=MAX_ROUTES).contains(&routes)
            || mask & 6 != 6
            || !(2..=MAX_IR_FRAMES).contains(&taps)
            || flags > 3
            || flags & 2 != 0 && mask & 1 == 0
            || bytes.len() != HEADER + routes * 2 * (1 + taps) * 4
        {
            return Err(Error::Profile);
        }
        let focus = [float(32), float(36), float(40)];
        if !bounded(&[float(24), float(28)]) || !bounded(&focus) || focus[0].abs() >= 0.9999 {
            return Err(Error::Profile);
        }
        let reverb = ReverbProfile::from_bytes(&bytes[44..HEADER])?;
        if reverb.sample_rate() != word(8) {
            return Err(Error::Profile);
        }
        let data: Vec<f32> = bytes[HEADER..]
            .as_chunks::<4>()
            .0
            .iter()
            .map(|b| f32::from_le_bytes(*b))
            .collect();
        if !bounded(&data) {
            return Err(Error::Profile);
        }
        Ok(Self {
            sample_rate: word(8),
            mask,
            taps,
            virtual_center: flags & 2 != 0,
            center_gain: float(24),
            residual_gain: float(28),
            focus,
            reverb: if flags & 1 != 0 { Some(reverb) } else { None },
            dry: data[..routes * 2].to_vec(),
            ir: data[routes * 2..].to_vec(),
        })
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
}

/// SDK Q30 control block. Read-only/computed slot 3 is ignored.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RoomControls {
    raw: [u32; 12],
}
impl RoomControls {
    pub fn from_q30(raw: [u32; 12]) -> Result<Self, Error> {
        if [0, 4, 6].iter().any(|&i| raw[i] > 1)
            || [1, 5, 7, 8, 9, 10, 11].iter().any(|&i| raw[i] > (1 << 30))
            || !(0x0409c28c..=0x40000000).contains(&raw[2])
        {
            return Err(Error::Profile);
        }
        Ok(Self { raw })
    }
    fn gain(self, i: usize) -> f32 {
        self.raw[i] as f32 * 9.313226e-10
    }
    fn input_gain(self) -> f32 {
        (1.0 / self.gain(2)) * 0.0630957
    }
    /// SDK getter representation, including the computed overall gain in slot 3.
    pub fn q30(self) -> [u32; 12] {
        let mut raw = self.raw;
        raw[3] = self.overall_gain_q30();
        raw
    }
    /// Room gain reported to the 96 kHz high-band compensation stage.
    pub fn overall_gain_q30(self) -> u32 {
        if self.raw[0] != 0 {
            1 << 30
        } else {
            let output = self.gain(if self.raw[4] == 0 { 5 } else { 1 });
            ((self.input_gain() * output) * 1.0737418e9) as u32
        }
    }
}

#[derive(Clone, Debug, Default)]
struct Focus {
    x1: f32,
    y1: f32,
}
impl Focus {
    fn sample(&mut self, x: f32, c: RoomControls, [a, b0, b1]: [f32; 3]) -> f32 {
        if c.raw[6] == 0 {
            return x * c.gain(11);
        }
        let x = x * c.gain(10);
        let y = (b1 * self.x1 + b0 * x) - a * self.y1;
        self.x1 = x;
        self.y1 = y;
        (y * c.gain(7) + x) * c.gain(9)
    }
    fn end_block(&mut self) {
        if f64::from(self.y1).abs() < 1e-15 {
            self.y1 = 0.0;
        }
    }
}

/// Fixed 256-frame room core. This API adds no adapter delay. It preserves all
/// room/Focus/convolution history and has no automatic IIR tail truncation.
/// App loudness, device correction, EQ and MBHL are separate outer stages.
#[derive(Clone, Debug)]
pub struct RoomProcessor {
    profile: Arc<RoomProfile>,
    layout: OutputLayout,
    controls: RoomControls,
    convolution: Convolution,
    reverb: Option<RoomReverb>,
    focus: Focus,
    routes: Vec<f32>,
    dry: [f32; BLOCK_FRAMES * 2],
    wet: [f32; BLOCK_FRAMES * 2],
    brir: [[f32; BLOCK_FRAMES]; 2],
}
impl RoomProcessor {
    pub fn sample_rate(&self) -> u32 {
        self.profile.sample_rate()
    }
    pub fn new(
        profile: RoomProfile,
        layout: OutputLayout,
        controls: RoomControls,
    ) -> Result<Self, Error> {
        let capacity = profile.taps;
        Self::with_capacity(profile, layout, controls, capacity)
    }
    /// Reserve a fixed convolution horizon for later models. Model changes may
    /// allocate and compute FFTs; processing and reset remain allocation-free.
    pub fn with_capacity(
        profile: RoomProfile,
        layout: OutputLayout,
        controls: RoomControls,
        max_impulse_frames: usize,
    ) -> Result<Self, Error> {
        let input_mask = speaker_bits(layout).iter().fold(0, |m, b| m | (1 << b));
        if profile.mask & input_mask != input_mask
            || !(profile.taps..=MAX_IR_FRAMES).contains(&max_impulse_frames)
        {
            return Err(Error::Profile);
        }
        let channels = profile.mask.count_ones() as usize;
        Ok(Self {
            convolution: Convolution::with_capacity(
                channels,
                profile.taps,
                &profile.ir,
                max_impulse_frames,
            ),
            reverb: profile.reverb.clone().map(RoomReverb::new),
            profile: Arc::new(profile),
            layout,
            controls,
            focus: Focus::default(),
            routes: vec![0.; channels * BLOCK_FRAMES],
            dry: [0.; BLOCK_FRAMES * 2],
            wet: [0.; BLOCK_FRAMES * 2],
            brir: [[0.; BLOCK_FRAMES]; 2],
        })
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.layout
    }
    pub(super) fn supports_layout(&self, layout: OutputLayout) -> bool {
        speaker_bits(layout)
            .iter()
            .all(|&bit| self.profile.mask & (1 << bit) != 0)
    }
    // APP changes its routing mask without resetting room DSP histories.
    pub(super) fn set_input_layout(&mut self, layout: OutputLayout) -> Result<(), Error> {
        if !self.supports_layout(layout) {
            return Err(Error::Profile);
        }
        self.layout = layout;
        Ok(())
    }
    pub fn impulse_frames(&self) -> usize {
        self.profile.taps
    }
    pub fn controls(&self) -> RoomControls {
        self.controls
    }
    /// Apply validated controls without clearing Focus, convolution or reverb
    /// history. Bypassed stages retain their history until enabled again.
    pub fn set_controls(&mut self, controls: RoomControls) {
        self.controls = controls;
    }
    /// Replace a same-rate model without losing accumulated convolution tails
    /// or Focus/IIR histories. Reverb delays/feedback are cleared, even when
    /// selecting the same model again. Controls and input layout stay selected.
    /// This control operation allocates and computes the new filter spectra.
    pub fn set_profile(&mut self, profile: RoomProfile) -> Result<(), Error> {
        self.set_profile_and_layout(profile, self.layout)
    }
    pub(super) fn set_profile_and_layout(
        &mut self,
        profile: RoomProfile,
        layout: OutputLayout,
    ) -> Result<(), Error> {
        let input_mask = speaker_bits(layout).iter().fold(0, |m, b| m | (1 << b));
        if profile.sample_rate() != self.sample_rate()
            || profile.mask & input_mask != input_mask
            || profile.taps > self.convolution.capacity_frames()
        {
            return Err(Error::Profile);
        }
        let channels = profile.mask.count_ones() as usize;
        self.convolution
            .set_filters(channels, profile.taps, &profile.ir);
        if let Some(next) = profile.reverb.clone() {
            if let Some(current) = &mut self.reverb {
                current.set_profile(next);
            } else {
                self.reverb = Some(RoomReverb::new(next));
            }
        }
        // Disabled reverb keeps its frozen filter history for the next model.
        self.routes.resize(channels * BLOCK_FRAMES, 0.);
        self.profile = Arc::new(profile);
        self.layout = layout;
        Ok(())
    }
    pub fn reset(&mut self) {
        self.convolution.reset();
        if let Some(r) = &mut self.reverb {
            r.reset();
        }
        self.focus = Focus::default();
        self.routes.fill(0.);
        self.dry.fill(0.);
        self.wet.fill(0.);
        self.brir.fill([0.; BLOCK_FRAMES]);
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        if input.len() != BLOCK_FRAMES * self.layout.channels() || output.len() < BLOCK_FRAMES * 2 {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        self.process_validated(input, output);
        Ok(BLOCK_FRAMES)
    }
    /// The APP may bypass a six-channel room with its original stereo input.
    /// No Focus, convolution or reverb history advances along this path.
    pub(super) fn process_bypass(
        &self,
        input: &[f32],
        layout: OutputLayout,
        output: &mut [f32],
    ) -> bool {
        let c = self.controls;
        let channels = layout.channels();
        if c.raw[0] == 1 {
            for (src, dst) in input
                .chunks_exact(channels)
                .zip(output.as_chunks_mut::<2>().0.iter_mut())
            {
                dst[0] = src[0];
                dst[1] = src[1];
            }
            return true;
        }
        if c.raw[4] == 0 {
            for (src, dst) in input
                .chunks_exact(channels)
                .zip(output.as_chunks_mut::<2>().0.iter_mut())
            {
                if channels == 2 {
                    dst[0] = (src[0] * c.input_gain()) * c.gain(5);
                    dst[1] = (src[1] * c.input_gain()) * c.gain(5);
                } else {
                    dst.fill(0.);
                    let scale = if channels == 6 {
                        0.70711017
                    } else if channels == 8 {
                        0.6324592
                    } else {
                        0.57735395
                    };
                    // SDK accumulation order is ascending speaker bit, not native order.
                    let order = if layout == OutputLayout::Surround71 {
                        [2, 0, 1, 3, 4, 5, 6, 7, 8, 9]
                    } else {
                        [2, 0, 1, 4, 5, 3, 6, 7, 8, 9]
                    };
                    for ch in order.into_iter().take(channels) {
                        let gains = match ch {
                            0 => [1., 0.],
                            1 => [0., 1.],
                            2 => [BYPASS_SURROUND, BYPASS_SURROUND],
                            3 => [0., 0.],
                            4 | 6 | 8 => [BYPASS_SURROUND, 0.],
                            _ => [0., BYPASS_SURROUND],
                        };
                        for ear in 0..2 {
                            if gains[ear] != 0. {
                                dst[ear] += (src[ch] * c.input_gain()) * (scale * gains[ear]);
                            }
                        }
                    }
                    dst[0] *= c.gain(5);
                    dst[1] *= c.gain(5);
                }
            }
            return true;
        }
        false
    }
    pub(super) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        if self.process_bypass(input, self.layout, output) {
            return;
        }
        let c = self.controls;
        let channels = self.layout.channels();
        self.routes.fill(0.);
        self.dry.fill(0.);
        let mask = self.profile.mask;
        let mut active = [0; MAX_ROUTES];
        let mut pending = mask;
        let mut count = 0;
        while pending != 0 {
            active[count] = pending.trailing_zeros() as usize;
            pending &= pending - 1;
            count += 1;
        }
        let active = &active[..count];
        for (i, src) in input.chunks_exact(channels).enumerate() {
            let mut values = [0.; 32];
            for (ch, &v) in src.iter().enumerate() {
                values[speaker_bits(self.layout)[ch] as usize] = v * c.input_gain();
            }
            if channels > 2 {
                values[0] = self.focus.sample(values[0], c, self.profile.focus);
            } else if self.profile.virtual_center {
                let mid = values[1] * 0.5 + values[2] * 0.5;
                let side = values[1] * 0.5 - values[2] * 0.5;
                values[0] = self.profile.center_gain * mid;
                let residual = self.profile.residual_gain * mid;
                values[1] = side + residual;
                values[2] = residual - side;
            } else if c.raw[6] != 0 {
                let mid = values[1] * 0.5 + values[2] * 0.5;
                let center = self.focus.sample(mid, c, self.profile.focus) * c.gain(8);
                values[1] += center;
                values[2] += center;
            } else {
                values[1] *= c.gain(11);
                values[2] *= c.gain(11);
            }
            route_sample(
                &values,
                active,
                &self.profile.dry,
                &mut self.routes,
                &mut self.dry,
                i,
            );
        }
        self.focus.end_block();
        self.convolution.render(&self.routes, &mut self.brir);
        if let Some(reverb) = self
            .reverb
            .as_mut()
            .filter(|_| self.profile.reverb.is_some())
        {
            reverb.process_validated(&self.dry, &mut self.wet);
        } else {
            self.wet.copy_from_slice(&self.dry);
        }
        for (i, dst) in output[..BLOCK_FRAMES * 2]
            .as_chunks_mut::<2>()
            .0
            .iter_mut()
            .enumerate()
        {
            for (ear, x) in dst.iter_mut().enumerate() {
                *x = (self.wet[2 * i + ear] + self.brir[ear][i]) * c.gain(1);
            }
        }
    }
}

fn route_sample(
    values: &[f32; 32],
    active: &[usize],
    gains: &[f32],
    routes: &mut [f32],
    dry: &mut [f32],
    sample: usize,
) {
    for (route, &bit) in active.iter().enumerate() {
        let value = values[bit];
        routes[route * BLOCK_FRAMES + sample] = value;
        for ear in 0..2 {
            let gain = gains[route * 2 + ear];
            if gain != 0. {
                dry[sample * 2 + ear] += value * gain;
            }
        }
    }
}

/// Arbitrary-chunk adapter with 256 frames of explicitly reported buffering.
/// Feed caller-selected silence for the room tail, then finish to drain delayed
/// audio only. All IIR history is retained in clone and cleared by reset.
#[derive(Clone, Debug)]
pub struct RoomRenderer {
    processor: RoomProcessor,
    input: Vec<f32>,
    output: [f32; BLOCK_FRAMES * 2],
    position: usize,
    has_input: bool,
    remaining: Option<usize>,
}
impl RoomRenderer {
    pub fn new(processor: RoomProcessor) -> Self {
        Self {
            input: vec![0.; processor.layout.channels() * BLOCK_FRAMES],
            processor,
            output: [0.; BLOCK_FRAMES * 2],
            position: 0,
            has_input: false,
            remaining: None,
        }
    }
    pub fn input_layout(&self) -> OutputLayout {
        self.processor.layout
    }
    pub fn latency_frames(&self) -> usize {
        BLOCK_FRAMES
    }
    /// Update at a complete input-block boundary; already rendered audio keeps
    /// its original controls. Rejected updates leave all pending data untouched.
    pub fn set_controls(&mut self, controls: RoomControls) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_controls(controls);
        Ok(())
    }
    /// The same block-boundary contract as controls; pending PCM is preserved.
    pub fn set_profile(&mut self, profile: RoomProfile) -> Result<(), Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        if self.position != 0 {
            return Err(Error::Buffer);
        }
        self.processor.set_profile(profile)
    }
    pub fn reset(&mut self) {
        self.processor.reset();
        self.input.fill(0.);
        self.output.fill(0.);
        self.position = 0;
        self.has_input = false;
        self.remaining = None;
    }
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        if self.remaining.is_some() {
            return Err(Error::Finished);
        }
        let ch = self.input_layout().channels();
        let n = input.len() / ch;
        if !input.len().is_multiple_of(ch)
            || !(1..=MAX_INPUT_FRAMES).contains(&n)
            || output.len() < n * 2
        {
            return Err(Error::Buffer);
        }
        if !bounded(input) {
            return Err(Error::Samples);
        }
        for (src, dst) in input
            .chunks_exact(ch)
            .zip(output.as_chunks_mut::<2>().0.iter_mut())
        {
            self.advance(Some(src), dst);
        }
        self.has_input = true;
        Ok(n)
    }
    pub fn finish(&mut self) {
        if self.remaining.is_none() {
            self.remaining = Some(if self.has_input { BLOCK_FRAMES } else { 0 });
        }
    }
    pub fn drain_into(&mut self, output: &mut [f32]) -> Result<usize, Error> {
        let remain = self.remaining.ok_or(Error::Finished)?;
        if remain == 0 {
            return Ok(0);
        }
        if output.len() < 2 || !output.len().is_multiple_of(2) {
            return Err(Error::Buffer);
        }
        let n = remain.min(output.len() / 2).min(MAX_INPUT_FRAMES);
        for dst in output[..n * 2].as_chunks_mut::<2>().0.iter_mut() {
            self.advance(None, dst);
        }
        self.remaining = Some(remain - n);
        Ok(n)
    }
    fn advance(&mut self, src: Option<&[f32]>, dst: &mut [f32]) {
        let ch = self.input_layout().channels();
        let input = &mut self.input[self.position * ch..(self.position + 1) * ch];
        if let Some(src) = src {
            input.copy_from_slice(src);
        } else {
            input.fill(0.);
        }
        dst.copy_from_slice(&self.output[self.position * 2..self.position * 2 + 2]);
        self.position += 1;
        if self.position == BLOCK_FRAMES {
            self.processor
                .process_validated(&self.input, &mut self.output);
            self.position = 0;
        }
    }
}
