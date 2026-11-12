//! Long-term synthesis, delayed deemphasis and full-band sample normalization.
use crate::{CodingMode, FullBandError, FullBandPrefix, LongTermParameters, SynthesisFrame};

mod tables;

/// One full-band substream, before channel mapping, mixing and session timing.
#[derive(Debug, Clone, PartialEq)]
pub struct TimeDomainFrame {
    pub samples: [[f32; 1024]; 2],
}

/// Isolated state after IMDCT. Both controls follow its one-frame output delay.
#[derive(Debug, Clone, PartialEq)]
pub struct TimeDomainSynthesis {
    channels: u8,
    previous: LongTermParameters,
    pending: LongTermParameters,
    history: [[f32; 1024]; 2],
    deemphasis_pending: bool,
    deemphasis_history: [f32; 2],
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(TimeDomainSynthesis {
    channels,
    previous,
    pending,
    history,
    deemphasis_pending,
    deemphasis_history,
});

impl TimeDomainSynthesis {
    pub fn new(channels: u8) -> Result<Self, FullBandError> {
        if !(1..=2).contains(&channels) {
            return Err(FullBandError::Unsupported("time-domain channel count"));
        }
        Ok(Self {
            channels,
            previous: LongTermParameters::default(),
            pending: LongTermParameters::default(),
            history: [[0.; 1024]; 2],
            deemphasis_pending: true,
            deemphasis_history: [0.; 2],
        })
    }

    /// Clear only this module; the owning decoder must also reset every prior stage.
    pub fn reset(&mut self) {
        self.previous = LongTermParameters::default();
        self.pending = LongTermParameters::default();
        self.history = [[0.; 1024]; 2];
        self.deemphasis_pending = true;
        self.deemphasis_history = [0.; 2];
    }

    pub fn previous_parameters(&self) -> LongTermParameters {
        self.previous
    }
    pub fn pending_parameters(&self) -> LongTermParameters {
        self.pending
    }
    pub fn history(&self) -> &[[f32; 1024]; 2] {
        &self.history
    }
    pub fn pending_deemphasis(&self) -> bool {
        self.deemphasis_pending
    }
    pub fn deemphasis_history(&self) -> &[f32; 2] {
        &self.deemphasis_history
    }

    pub fn process(
        &mut self,
        prefix: &FullBandPrefix,
        deemphasis: bool,
        input: &SynthesisFrame,
    ) -> Result<TimeDomainFrame, FullBandError> {
        prefix.validate()?;
        if prefix.channels != self.channels
            || (prefix.coding_mode == CodingMode::Silent
                && prefix.long_term != LongTermParameters::default())
        {
            return Err(FullBandError::Invalid("time-domain prefix"));
        }
        // Silent and single-channel coding still contain previous-frame overlap.
        // Ordinary sync resets syntax prediction, not these synthesis histories.
        self.process_parameters(prefix.long_term, deemphasis, &input.samples)
    }

    /// Process IMDCT samples using last frame's controls; queue the current ones.
    /// Fixed-size scratch, no allocations. Invalid data/overflow commits no state.
    pub fn process_parameters(
        &mut self,
        parameters: LongTermParameters,
        deemphasis: bool,
        input: &[[f32; 1024]; 2],
    ) -> Result<TimeDomainFrame, FullBandError> {
        if parameters.filter_index > 28
            || (parameters.lag == 0 && parameters.filter_index != 0)
            || (parameters.lag != 0 && !(3..=1022).contains(&parameters.lag))
        {
            return Err(FullBandError::Invalid("long-term parameters"));
        }
        if !crate::all_finite(input.as_flattened())
            || input[self.channels as usize..]
                .iter()
                .flatten()
                .any(|&v| v != 0.)
        {
            return Err(FullBandError::Invalid("time-domain input"));
        }
        let mut history = [[0.; 1024]; 2];
        let mut samples = [[0.; 1024]; 2];
        let mut deem_history = self.deemphasis_history;
        for channel in 0..self.channels as usize {
            let mut work = [0.; 2048];
            work[..1024].copy_from_slice(&self.history[channel]);
            work[1024..].copy_from_slice(&input[channel]);
            filter(&mut work, self.previous, self.pending);
            history[channel].copy_from_slice(&work[1024..]);
        }
        if self.channels == 2 {
            normalize_samples::<2>(
                &history,
                &mut samples,
                self.deemphasis_pending,
                &mut deem_history,
            );
        } else {
            normalize_samples::<1>(
                &history,
                &mut samples,
                self.deemphasis_pending,
                &mut deem_history,
            );
        }
        if !crate::all_finite(history.as_flattened())
            || !crate::all_finite(samples.as_flattened())
            || !crate::all_finite(&deem_history)
        {
            return Err(FullBandError::Invalid("time-domain arithmetic overflow"));
        }
        self.history = history;
        self.deemphasis_history = deem_history;
        self.previous = self.pending;
        self.pending = parameters;
        self.deemphasis_pending = deemphasis;
        Ok(TimeDomainFrame { samples })
    }
}

fn normalize_samples<const CHANNELS: usize>(
    history: &[[f32; 1024]; 2],
    samples: &mut [[f32; 1024]; 2],
    deemphasis: bool,
    deem_history: &mut [f32; 2],
) {
    if deemphasis {
        // The channel recurrences are independent. Pair their updates while
        // preserving every add/multiply and the sample order within a channel.
        for i in 0..1024 {
            for channel in 0..CHANNELS {
                let value = deem_history[channel] + history[channel][i];
                deem_history[channel] = 0.85_f32 * value;
                samples[channel][i] = value * (1. / 32768.);
            }
        }
    } else {
        for (output, input) in samples[..CHANNELS].iter_mut().zip(history) {
            for (out, &lts) in output.iter_mut().zip(input) {
                *out = lts * (1. / 32768.);
            }
        }
    }
}

fn prediction(work: &[f32; 2048], i: usize, lag: u16, gain: [f32; 3]) -> f32 {
    let at = i - usize::from(lag);
    ((work[i] + gain[0] * work[at]) + gain[1] * (work[at + 1] + work[at - 1]))
        + gain[2] * (work[at + 2] + work[at - 2])
}

fn filter(work: &mut [f32; 2048], previous: LongTermParameters, current: LongTermParameters) {
    let old_on = previous.filter_index != 0;
    let new_on = current.filter_index != 0;
    if !old_on && !new_on {
        return;
    }
    let old = tables::CODEBOOK[previous.filter_index as usize];
    let new = tables::CODEBOOK[current.filter_index as usize];
    let diff = (new[0] - old[0]).abs();
    let window = if diff < 0.25 {
        &tables::LOW
    } else if diff < 0.5 {
        &tables::MID
    } else {
        &tables::HIGH
    };
    for (n, &window_bits) in window.iter().enumerate() {
        let i = 1024 + n;
        let mid = f32::from_bits(tables::MID[n]);
        work[i] = if old_on && new_on && previous.lag == current.lag && current.lag != 15 {
            let gain = if previous.filter_index == current.filter_index {
                new
            } else {
                let w = f32::from_bits(window_bits);
                std::array::from_fn(|k| old[k] + (new[k] - old[k]) * w)
            };
            prediction(work, i, current.lag, gain)
        } else if !new_on {
            prediction(work, i, previous.lag, old.map(|g| g * (1. - mid)))
        } else if !old_on {
            prediction(work, i, current.lag, new.map(|g| g * mid))
        } else {
            // Use output interpolation for lag changes and lag 15.
            let a = prediction(work, i, previous.lag, old);
            let b = prediction(work, i, current.lag, new);
            a + mid * (b - a)
        };
    }
    if new_on {
        steady_filter(work, current.lag, new);
    }
}

fn steady_filter(work: &mut [f32; 2048], lag: u16, gain: [f32; 3]) {
    // For lag >= 6, four consecutive outputs read only samples before the
    // group. Shorter lags have intra-group feedback and must remain scalar.
    let mut i = 1126;
    if lag >= 6 {
        while i + 4 <= work.len() {
            let at = i - usize::from(lag);
            let (history, output) = work.split_at_mut(i);
            let output: &mut [f32; 4] = (&mut output[..4]).try_into().unwrap();
            let center = &history[at..at + 4];
            let plus_one = &history[at + 1..at + 5];
            let minus_one = &history[at - 1..at + 3];
            let plus_two = &history[at + 2..at + 6];
            let minus_two = &history[at - 2..at + 2];
            for lane in 0..4 {
                output[lane] = ((output[lane] + gain[0] * center[lane])
                    + gain[1] * (plus_one[lane] + minus_one[lane]))
                    + gain[2] * (plus_two[lane] + minus_two[lane]);
            }
            i += 4;
        }
    }
    for i in i..work.len() {
        work[i] = prediction(work, i, lag, gain);
    }
}

#[cfg(test)]
mod tests;
