//! Normalized bands after spectral hole filling and TF/MS restoration.
use super::hole_fill::{self, Band, HoleFill};
use super::reconstruction::{PulseReconstruction, Reconstructor};
use super::{Partition, PulseReconstructionEvent, SpectralEvent, SpectralFrame, transform};
use crate::{AllocationFrame, FullBandError, FullBandPrefix};

pub use super::hole_fill::HoleFillCounts;

/// Frame-local, normalized LR bands in the frame's frequency order. Final band
/// energy, temporal hole filling and IMDCT/LTS have not been applied; this is
/// not a complete MDCT spectrum or playable PCM.
#[derive(Debug, Clone, PartialEq)]
pub struct NormalizedSpectrum {
    pub vectors: [[f32; 1024]; 2],
    pub(super) bands: u8,
    pub(super) channels: u8,
    pub(super) coding: crate::CodingMode,
    /// Local waveform PRNG after SHF, to be passed to temporal hole filling.
    /// This does not replace the streamset's independent seed sequence.
    pub noise_seed: u32,
    pub hole_fill_counts: HoleFillCounts,
}

impl NormalizedSpectrum {
    /// Borrow the represented bands of both planes in frequency order.
    pub fn bands(&self) -> impl Iterator<Item = [&[f32]; 2]> {
        crate::allocation_tables::BAND_SIZES[..usize::from(self.bands)]
            .iter()
            .scan(0, |offset, &n| {
                let start = *offset;
                *offset += n as usize;
                Some([
                    &self.vectors[0][start..*offset],
                    &self.vectors[1][start..*offset],
                ])
            })
    }

    pub fn read(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
        noise_seed: u32,
    ) -> Result<(SpectralFrame, Self), FullBandError> {
        Self::read_with_observers(
            prefix,
            payload,
            start_bit,
            allocation,
            fine_lognorms,
            noise_seed,
            (|_| {}, |_| {}),
        )
    }

    /// Preserve independent integer/pulse observations while restoring the
    /// bands from the original bitstream. Failed observations are partial;
    /// callers must commit parser/energy history only after the full frame.
    pub fn read_with_observers(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
        noise_seed: u32,
        observers: (
            impl FnMut(SpectralEvent<'_>),
            impl FnMut(PulseReconstructionEvent<'_>),
        ),
    ) -> Result<(SpectralFrame, Self), FullBandError> {
        let (integers, mut pulses) = observers;
        let mut output = PulseReconstruction {
            vectors: [[0.0; 1024]; 2],
            stereo_norms: [[0.0; 2]; 22],
        };
        let mut rebuilder = Reconstructor {
            output: &mut output,
            observe: &mut pulses,
            normalized: Some(Context::new(noise_seed, prefix.spectral_hole_fill)),
        };
        let frame = SpectralFrame::read_inner(
            prefix,
            payload,
            start_bit,
            allocation,
            fine_lognorms,
            integers,
            Some(&mut rebuilder),
        )?;
        let context = rebuilder
            .normalized
            .as_ref()
            .expect("normalized reconstruction context");
        let noise_seed = context.seed;
        let hole_fill_counts = context.counts;
        Ok((
            frame,
            Self {
                vectors: output.vectors,
                bands: prefix.effective_bands,
                channels: prefix.channels,
                coding: prefix.coding_mode,
                noise_seed,
                hole_fill_counts,
            },
        ))
    }
}

pub(super) struct Context {
    holes: HoleFill,
    enabled: bool,
    band: Option<Band>,
    seed: u32,
    counts: HoleFillCounts,
}

impl Context {
    fn new(seed: u32, enabled: bool) -> Self {
        Self {
            holes: HoleFill::default(),
            enabled,
            band: None,
            seed,
            counts: HoleFillCounts::default(),
        }
    }

    pub fn begin_band(&mut self, band: Band, energy: &[[i32; 22]; 2]) -> Result<(), FullBandError> {
        self.band = Some(band);
        if self.enabled {
            self.holes.prepare(band, energy)?;
        }
        Ok(())
    }

    pub fn root_fill_allowed(&self) -> bool {
        self.band
            .expect("band initialized before partitions")
            .stereo
            != 3
    }

    pub fn begin_channel(&mut self, channel: usize) {
        let band = self.band.expect("band initialized before channels");
        if self.enabled && self.holes.available {
            transform::prepare(
                &mut self.holes.sources[channel][..band.length],
                band.base_blocks,
                band.offset,
                band.change,
            );
        }
    }

    pub fn zero_partition(
        &mut self,
        partition: Partition,
        vector: &mut [f32],
    ) -> Result<(), FullBandError> {
        if !self.enabled {
            return Ok(());
        }
        let band = self.band.expect("band initialized before partitions");
        let source = self.holes.available.then(|| {
            let offset = partition.offset - band.offset;
            &self.holes.sources[partition.channel][offset..offset + partition.length]
        });
        hole_fill::fill(
            vector,
            source,
            partition.gain,
            partition.fill,
            &mut self.seed,
            &mut self.counts,
        )
    }

    pub fn finish_channel(&self, channel: usize, vectors: &mut [[f32; 1024]; 2]) {
        let band = self.band.expect("band initialized before channels");
        transform::restore(
            &mut vectors[channel][band.offset..band.offset + band.length],
            band.base_blocks,
            band.offset,
            band.change,
        );
    }

    pub fn finish_band(
        &mut self,
        output: &mut PulseReconstruction,
        energy: &[[i32; 22]; 2],
    ) -> Result<(), FullBandError> {
        let band = self.band.expect("band initialized before completion");
        if matches!(band.stereo, 1 | 3) {
            let [mid_gain, side_gain] = output.stereo_norms[band.index];
            for i in band.offset..band.offset + band.length {
                let mid = output.vectors[0][i] * mid_gain;
                let side = output.vectors[1][i] * side_gain;
                output.vectors[0][i] = mid + side;
                output.vectors[1][i] = mid - side;
            }
            for vector in &mut output.vectors {
                hole_fill::normalize(&mut vector[band.offset..band.offset + band.length], 1.0)?;
            }
        }
        if self.enabled {
            self.holes.store(band, &output.vectors, energy)?;
        }
        Ok(())
    }
}
