//! Four-line, 44.1/48 kHz HPX room reverb component.
//! Coefficients are supplied by the caller. No room model is embedded.
use super::{Error, MAX_INPUT_FRAMES, bounded};

#[cfg(test)]
mod tests;

/// Fixed size of the versioned BHPRVB01 component profile.
pub const PROFILE_BYTES: usize = 236;
/// Bound used by the observed SDK's allocated delay lines.
pub const MAX_DELAY_FRAMES: usize = 3739;

/// a1, a2, b0, b1, b2, with denominator 1 + a1 z^-1 + a2 z^-2.
pub type BiquadCoefficients = [f32; 5];

/// Input shaping (two stages), side/IACC, four absorption and two output filters.
/// All nine filters must be stable; absorption must be strictly contractive.
#[derive(Clone, Debug)]
pub struct ReverbProfile {
    sample_rate: u32,
    gain: f32,
    filters: [BiquadCoefficients; 9],
    attenuation: [f32; 4],
    delays: [usize; 4],
    output_delay: usize,
    early: bool,
}

impl ReverbProfile {
    /// The first two filters follow room-model order; stage 1 runs before stage 0.
    /// The legacy constructor truncates delay to 48 kHz samples, then subtracts
    /// for the late branch. Zero final delay is rejected (the SDK returns error).
    pub fn new(
        gain_db: f32,
        delay_ms: f32,
        filters: [BiquadCoefficients; 9],
        attenuation: [f32; 4],
        delays: [usize; 4],
    ) -> Result<Self, Error> {
        Self::with_sample_rate(gain_db, delay_ms, filters, attenuation, delays, 48000)
    }
    /// All coefficients and line lengths must come from the declared rate's model.
    pub fn with_sample_rate(
        gain_db: f32,
        delay_ms: f32,
        filters: [BiquadCoefficients; 9],
        attenuation: [f32; 4],
        delays: [usize; 4],
        sample_rate: u32,
    ) -> Result<Self, Error> {
        if !matches!(sample_rate, 44100 | 48000) {
            return Err(Error::Profile);
        }
        if !gain_db.is_finite()
            || !(-50.0..=50.0).contains(&gain_db)
            || gain_db == -50.0
            || !delay_ms.is_finite()
            || !(0.0..=10000.0).contains(&delay_ms)
            || delays.iter().any(|d| !(1..=MAX_DELAY_FRAMES).contains(d))
            || attenuation
                .iter()
                .any(|a| !a.is_finite() || !(0.0..=1.0).contains(a))
            || filters
                .iter()
                .enumerate()
                .any(|(i, f)| !valid_filter(*f, if (3..7).contains(&i) { 0.9999 } else { 16.0 }))
        {
            return Err(Error::Profile);
        }
        let requested = (delay_ms * sample_rate as f32 / 1000.0) as usize;
        let shortest = *delays.iter().min().unwrap();
        let early = requested < shortest;
        let output_delay = if early {
            requested
        } else {
            requested - shortest
        };
        if !(1..=MAX_DELAY_FRAMES).contains(&output_delay) {
            return Err(Error::Profile);
        }
        Ok(Self {
            sample_rate,
            gain: 10_f32.powf(gain_db / 20.0),
            filters,
            attenuation,
            delays,
            output_delay,
            early,
        })
    }

    /// BHPRVB01: rate u32, gain dB f32, delay ms f32, IACC Hz u32,
    /// nine biquads, four attenuations, four u32 line delays, all little endian.
    /// 44.1/48 kHz and enabled IACC (20..=20000 Hz) are accepted. Frequency is
    /// metadata: the actual side response comes from the supplied coefficients.
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, Error> {
        if bytes.len() != PROFILE_BYTES || &bytes[..8] != b"BHPRVB01" {
            return Err(Error::Profile);
        }
        let word = |n| u32::from_le_bytes(bytes[n..n + 4].try_into().unwrap());
        let float = |n| f32::from_bits(word(n));
        if !matches!(word(8), 44100 | 48000) || !(20..=20000).contains(&word(20)) {
            return Err(Error::Profile);
        }
        let filters = std::array::from_fn(|i| std::array::from_fn(|j| float(24 + 20 * i + 4 * j)));
        Self::with_sample_rate(
            float(12),
            float(16),
            filters,
            std::array::from_fn(|i| float(204 + 4 * i)),
            std::array::from_fn(|i| word(220 + 4 * i) as usize),
            word(8),
        )
    }
    pub fn sample_rate(&self) -> u32 {
        self.sample_rate
    }
}

// Jury stability plus an analytic bound on |H| over the entire unit circle.
// N(c)-limit^2 D(c) is quadratic in c=cos(w); check both ends and its maximum.
// This rejects stable but amplifying feedback, unlike pole checks alone.
pub(super) fn valid_filter(f: BiquadCoefficients, limit: f64) -> bool {
    if !bounded(&f) {
        return false;
    }
    let [a1, a2, b0, b1, b2] = f.map(f64::from);
    if 1.0 - a2 <= 1e-6 || 1.0 + a1 + a2 <= 1e-6 || 1.0 - a1 + a2 <= 1e-6 {
        return false;
    }
    let k = limit * limit;
    let q2 = 4.0 * (b0 * b2 - k * a2);
    let q1 = 2.0 * (b1 * (b0 + b2) - k * a1 * (1.0 + a2));
    let q0 = (b0 - b2).powi(2) + b1 * b1 - k * ((1.0 - a2).powi(2) + a1 * a1);
    let q = |c: f64| (q2 * c + q1) * c + q0;
    if q(-1.0) > 0.0 || q(1.0) > 0.0 {
        return false;
    }
    let vertex = -q1 / (2.0 * q2);
    q2 >= 0.0 || !(-1.0..=1.0).contains(&vertex) || q(vertex) <= 0.0
}

#[derive(Clone, Debug, Default)]
pub(super) struct Biquad {
    x1: f32,
    x2: f32,
    y1: f32,
    y2: f32,
}
impl Biquad {
    pub(super) fn sample(&mut self, x: f32, [a1, a2, b0, b1, b2]: BiquadCoefficients) -> f32 {
        // ARM64 flib order, separate multiplies/adds (no FMA).
        let y = -a2 * self.y2 + (-a1 * self.y1 + (b2 * self.x2 + (b1 * self.x1 + b0 * x)));
        self.x2 = self.x1;
        self.x1 = x;
        self.y2 = self.y1;
        self.y1 = y;
        y
    }
    pub(super) fn flush(&mut self, both: bool) {
        self.y1 = flush(self.y1, 1e-15);
        if both {
            self.y2 = flush(self.y2, 1e-15);
        }
    }
}
fn flush(x: f32, threshold: f64) -> f32 {
    if f64::from(x).abs() < threshold {
        0.0
    } else {
        x
    }
}

#[derive(Clone, Debug)]
struct Delay {
    samples: Vec<f32>,
    position: usize,
}
impl Delay {
    fn new(n: usize) -> Self {
        Self {
            samples: vec![0.0; n],
            position: 0,
        }
    }
    fn read(&self) -> f32 {
        self.samples[self.position]
    }
    fn apply(&mut self, x: f32) -> f32 {
        let result = self.read();
        self.samples[self.position] = x;
        self.position += 1;
        if self.position == self.samples.len() {
            self.position = 0;
        }
        result
    }
    fn reset(&mut self) {
        self.samples.fill(0.0);
        self.position = 0;
    }
}
fn hadamard(x: [f32; 4], paired: bool) -> [f32; 4] {
    std::array::from_fn(|row| {
        let w = |col: usize| {
            if (row & col).count_ones() & 1 == 0 {
                0.5
            } else {
                -0.5
            }
        };
        let first = x[0] * w(0) + x[1] * w(1);
        // FDN uses pairwise addition; the decorrelator adds left-to-right.
        if paired {
            first + (x[2] * w(2) + x[3] * w(3))
        } else {
            (first + x[2] * w(2)) + x[3] * w(3)
        }
    })
}
const MIX: [[f32; 4]; 2] = [[0.5, 0.5, -0.5, 0.5], [0.5, -0.5, 0.5, 0.5]];

/// Stateful wet stereo component. This does not mix BRIR or apply Focus/EQ.
/// One output frame per input frame, no adapter latency. Room delays remain.
/// Process/reset allocate nothing. Clone captures all recursive/delay history.
/// IIR tails have no finite exact end: feed an explicit, caller-chosen duration
/// of silence. No implicit tail truncation, normalization or limiter is applied.
#[derive(Clone, Debug)]
pub struct RoomReverb {
    profile: ReverbProfile,
    input: [[Biquad; 2]; 2],
    absorption: [Biquad; 4],
    output: [Biquad; 2],
    side: Biquad,
    allpass: [Delay; 4],
    lines: [Delay; 4],
    final_delay: [Delay; 2],
    feedback: [f32; 4],
}
impl RoomReverb {
    pub fn new(profile: ReverbProfile) -> Self {
        Self {
            input: Default::default(),
            absorption: Default::default(),
            output: Default::default(),
            side: Biquad::default(),
            allpass: [7, 11, 19, 37].map(Delay::new),
            lines: profile.delays.map(Delay::new),
            final_delay: std::array::from_fn(|_| Delay::new(profile.output_delay)),
            feedback: [0.0; 4],
            profile,
        }
    }
    pub fn reset(&mut self) {
        self.input = Default::default();
        self.absorption = Default::default();
        self.output = Default::default();
        self.side = Biquad::default();
        self.feedback.fill(0.0);
        for d in self
            .allpass
            .iter_mut()
            .chain(&mut self.lines)
            .chain(&mut self.final_delay)
        {
            d.reset();
        }
    }
    /// InitRoomModel clears delay/feedback histories, but the IIR setters only
    /// replace coefficients. Allocate new delay lengths before changing state.
    pub(super) fn set_profile(&mut self, profile: ReverbProfile) {
        let mut next = Self::new(profile);
        next.input = self.input.clone();
        next.absorption = self.absorption.clone();
        next.output = self.output.clone();
        next.side = self.side.clone();
        *self = next;
    }
    /// Interleaved stereo; 1..=1024 frames. Invalid input leaves state and output
    /// unchanged. The unused output suffix is untouched. Tiny state flushing at
    /// API block boundaries follows the SDK (so sub-threshold tails may vary).
    pub fn process_into(&mut self, input: &[f32], output: &mut [f32]) -> Result<usize, Error> {
        if input.is_empty()
            || !input.len().is_multiple_of(2)
            || input.len() > 2 * MAX_INPUT_FRAMES
            || !bounded(input)
        {
            return Err(Error::Samples);
        }
        if output.len() < input.len() {
            return Err(Error::Buffer);
        }
        self.process_validated(input, output);
        Ok(input.len() / 2)
    }
    // The room mixer validates the source/config and can exceed raw PCM's
    // public amplitude bound. It still supplies bounded, finite whole frames.
    pub(super) fn process_validated(&mut self, input: &[f32], output: &mut [f32]) {
        for (src, dst) in input
            .as_chunks::<2>()
            .0
            .iter()
            .zip(output.as_chunks_mut::<2>().0.iter_mut())
        {
            let shaped = std::array::from_fn(|ear| {
                let x = self.input[1][ear]
                    .sample(src[ear] * self.profile.gain, self.profile.filters[1]);
                self.input[0][ear].sample(x, self.profile.filters[0])
            });
            let wet = self.fdn(shaped);
            let mid = wet[0] + wet[1];
            let side = self.side.sample(wet[0] - wet[1], self.profile.filters[2]);
            dst[0] = (mid + side) * 0.5;
            dst[1] = (mid - side) * 0.5;
        }
        for b in self.input.iter_mut().flatten().chain(&mut self.output) {
            b.flush(true);
        }
        self.side.flush(false);
    }
    fn fdn(&mut self, input: [f32; 2]) -> [f32; 2] {
        let feedback = hadamard(self.feedback, true);
        let decorrelated = hadamard(std::array::from_fn(|i| self.allpass[i].read()), false);
        let mut early = [0.0; 4];
        for i in 0..4 {
            let x = (MIX[0][i] * input[0] + MIX[1][i] * input[1]) + feedback[i];
            let v = decorrelated[i] * 0.62 + x;
            early[i] = decorrelated[i] - v * 0.62;
            self.allpass[i].apply(self.profile.attenuation[i] * v);
            let filtered = self.absorption[i].sample(early[i], self.profile.filters[i + 3]);
            self.absorption[i].flush(true);
            self.feedback[i] = self.lines[i].apply(filtered);
        }
        let values = if self.profile.early {
            early
        } else {
            self.feedback
        };
        std::array::from_fn(|ear| {
            let m = MIX[ear];
            let x = ((values[0] * m[0] + values[1] * m[1]) + values[2] * m[2]) + values[3] * m[3];
            let filtered = self.output[ear].sample(x, self.profile.filters[7 + ear]);
            flush(self.final_delay[ear].apply(filtered), 1e-13)
        })
    }
}
