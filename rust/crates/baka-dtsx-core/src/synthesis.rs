//! Windowed inverse MDCT. Output still requires LTS, deemphasis and mapping.
use crate::{CodingMode, FullBandError, FullBandPrefix, TemporalSpectrum};

mod tables;
mod transform;

/// Allowed ACE transform lengths. Parsed streams currently select 128 or 1024.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SynthesisWindow {
    Samples128,
    Samples256,
    Samples512,
    Samples1024,
}

impl SynthesisWindow {
    pub fn samples(self) -> usize {
        match self {
            Self::Samples128 => 128,
            Self::Samples256 => 256,
            Self::Samples512 => 512,
            Self::Samples1024 => 1024,
        }
    }
}

/// Completed previous-frame time samples, before LTS/deemphasis and mixing.
#[derive(Debug, Clone, PartialEq)]
pub struct SynthesisFrame {
    pub samples: [[f32; 1024]; 2],
}

/// Independent mono/stereo synthesis history, with one 1024-sample frame delay.
#[derive(Debug, Clone, PartialEq)]
pub struct ImdctSynthesis {
    channels: u8,
    previous_window: SynthesisWindow,
    history: [[f32; 1024]; 2],
}
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(ImdctSynthesis {
    channels,
    previous_window,
    history
});

impl ImdctSynthesis {
    pub fn new(channels: u8) -> Result<Self, FullBandError> {
        if !(1..=2).contains(&channels) {
            return Err(FullBandError::Unsupported("synthesis channel count"));
        }
        Ok(Self {
            channels,
            previous_window: SynthesisWindow::Samples1024,
            history: [[0.; 1024]; 2],
        })
    }

    pub fn previous_window(&self) -> SynthesisWindow {
        self.previous_window
    }

    pub fn history(&self) -> &[[f32; 1024]; 2] {
        &self.history
    }

    /// Discard this instance's overlap history; not a complete codec seek/drain.
    pub fn reset(&mut self) {
        self.history = [[0.; 1024]; 2];
        self.previous_window = SynthesisWindow::Samples1024;
    }

    pub fn process(
        &mut self,
        prefix: &FullBandPrefix,
        spectrum: &TemporalSpectrum,
    ) -> Result<SynthesisFrame, FullBandError> {
        prefix.validate()?;
        if prefix.channels != self.channels {
            return Err(FullBandError::Invalid("synthesis channel mismatch"));
        }
        for (channel, plane) in spectrum.vectors.iter().enumerate() {
            let inactive = prefix.coding_mode == CodingMode::Silent
                || (prefix.coding_mode == CodingMode::LeftOnly && channel == 1)
                || (prefix.coding_mode == CodingMode::RightOnly && channel == 0);
            if inactive && plane.iter().any(|&v| v != 0.) {
                return Err(FullBandError::Invalid("synthesis inactive channel"));
            }
        }
        let window = if prefix.short_mdct && prefix.coding_mode != CodingMode::Silent {
            SynthesisWindow::Samples128
        } else {
            SynthesisWindow::Samples1024
        };
        self.process_windowed(window, &spectrum.vectors)
    }

    /// Transform an already reconstructed spectrum. Short blocks are interleaved
    /// by time within each frequency. Fixed scratch arrays; no heap allocation.
    /// Failure commits neither samples nor history. Ordinary sync does not reset.
    pub fn process_windowed(
        &mut self,
        window: SynthesisWindow,
        spectrum: &[[f32; 1024]; 2],
    ) -> Result<SynthesisFrame, FullBandError> {
        if !crate::all_finite(spectrum.as_flattened())
            || spectrum[self.channels as usize..]
                .iter()
                .flatten()
                .any(|&v| v != 0.)
        {
            return Err(FullBandError::Invalid("invalid synthesis spectrum"));
        }
        let n = window.samples();
        let blocks = 1024 / n;
        let scale = 1.0 / (n as f32).sqrt();
        let mut history = [[0.; 1024]; 2];
        let mut completed = self.history;
        for channel in 0..self.channels as usize {
            let current = &mut history[channel];
            for block in 0..blocks {
                let start = block * n;
                transform::inverse_interleaved(
                    &spectrum[channel],
                    block,
                    blocks,
                    &mut current[start..start + n],
                    scale,
                );
                if block == 0 {
                    let overlap = n.min(self.previous_window.samples());
                    transform::overlap(
                        &mut completed[channel][1024 - overlap / 2..],
                        &mut current[..overlap / 2],
                        overlap,
                    );
                } else {
                    let (prior, next) = current.split_at_mut(start);
                    transform::overlap(&mut prior[start - n / 2..], &mut next[..n / 2], n);
                }
            }
        }
        if !crate::all_finite(history.as_flattened())
            || !crate::all_finite(completed.as_flattened())
        {
            return Err(FullBandError::Invalid("synthesis arithmetic overflow"));
        }
        self.history = history;
        self.previous_window = window;
        Ok(SynthesisFrame { samples: completed })
    }
}

#[cfg(test)]
mod tests;
