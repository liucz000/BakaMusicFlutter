//! Shared fixed-block convolution; arbitrary input buffering belongs to callers.
use super::{
    BLOCK_FRAMES, FFT_SIZE,
    fft::{Complex, RealFft},
};
use std::sync::Arc;

const SPECTRUM_BINS: usize = BLOCK_FRAMES + 1;

#[derive(Debug)]
struct Filters {
    channels: usize,
    partitions: usize,
    spectra: Vec<Complex>,
    fft: RealFft,
}

impl Filters {
    fn new(channels: usize, taps: usize, coefficients: &[f32], partitions: usize) -> Self {
        let fft = RealFft::new();
        let mut real_scratch = [0.; FFT_SIZE];
        let mut spectra = vec![Complex::default(); channels * 2 * partitions * SPECTRUM_BINS];
        for (route, ir) in coefficients.chunks_exact(taps).enumerate() {
            for part in 0..partitions {
                let segment = ir.get(part * BLOCK_FRAMES..).unwrap_or(&[]);
                let segment = &segment[..segment.len().min(BLOCK_FRAMES)];
                let start = (route * partitions + part) * SPECTRUM_BINS;
                let spectrum = &mut spectra[start..start + SPECTRUM_BINS];
                fft.forward(segment, spectrum, &mut real_scratch);
            }
        }
        Self {
            channels,
            partitions,
            spectra,
            fft,
        }
    }
}

#[derive(Debug, Clone)]
pub(super) struct Convolution {
    filters: Arc<Filters>,
    capacity_frames: usize,
    future: Vec<Complex>,
    overlap: [[f32; BLOCK_FRAMES]; 2],
    scratch: Vec<Complex>,
    real_scratch: [f32; FFT_SIZE],
    slot: usize,
}
impl Convolution {
    pub(super) fn new(channels: usize, taps: usize, coefficients: &[f32]) -> Self {
        Self::with_capacity(channels, taps, coefficients, taps)
    }
    pub(super) fn with_capacity(
        channels: usize,
        taps: usize,
        coefficients: &[f32],
        capacity_frames: usize,
    ) -> Self {
        let partitions = capacity_frames.div_ceil(BLOCK_FRAMES);
        Self {
            filters: Arc::new(Filters::new(channels, taps, coefficients, partitions)),
            capacity_frames,
            future: vec![Complex::default(); 2 * partitions * SPECTRUM_BINS],
            overlap: [[0.; BLOCK_FRAMES]; 2],
            scratch: vec![Complex::default(); SPECTRUM_BINS],
            real_scratch: [0.; FFT_SIZE],
            slot: 0,
        }
    }
    pub(super) fn capacity_frames(&self) -> usize {
        self.capacity_frames
    }
    /// The room validates capacity before calling. Keep accumulated spectra,
    /// overlap and ring position, including contributions from removed routes.
    pub(super) fn set_filters(&mut self, channels: usize, taps: usize, coefficients: &[f32]) {
        debug_assert!(taps <= self.capacity_frames);
        self.filters = Arc::new(Filters::new(
            channels,
            taps,
            coefficients,
            self.filters.partitions,
        ));
    }
    pub(super) fn reset(&mut self) {
        self.future.fill(Complex::default());
        self.overlap.fill([0.; BLOCK_FRAMES]);
        self.scratch.fill(Complex::default());
        self.real_scratch.fill(0.);
        self.slot = 0;
    }
    /// Planar source channels and planar L/R. No adapter delay; exactly one block.
    pub(super) fn render(&mut self, input: &[f32], output: &mut [[f32; BLOCK_FRAMES]; 2]) {
        let bank = &self.filters;
        for c in 0..bank.channels {
            bank.fft.forward(
                &input[c * BLOCK_FRAMES..(c + 1) * BLOCK_FRAMES],
                &mut self.scratch,
                &mut self.real_scratch,
            );
            for ear in 0..2 {
                for part in 0..bank.partitions {
                    let future = (ear * bank.partitions + (self.slot + part) % bank.partitions)
                        * SPECTRUM_BINS;
                    let filter = ((c * 2 + ear) * bank.partitions + part) * SPECTRUM_BINS;
                    // Check each partition once. Disjoint contiguous slices let
                    // LLVM vectorize independent bins without changing the
                    // channel/partition accumulation or f32 arithmetic order.
                    let future = &mut self.future[future..future + SPECTRUM_BINS];
                    let filter = &bank.spectra[filter..filter + SPECTRUM_BINS];
                    for ((sum, &input), &coefficient) in
                        future.iter_mut().zip(&self.scratch).zip(filter)
                    {
                        sum.add_product(input, coefficient);
                    }
                }
            }
        }
        for (ear, out) in output.iter_mut().enumerate() {
            let start = (ear * bank.partitions + self.slot) * SPECTRUM_BINS;
            self.scratch
                .copy_from_slice(&self.future[start..start + SPECTRUM_BINS]);
            self.future[start..start + SPECTRUM_BINS].fill(Complex::default());
            bank.fft.inverse_ola(
                &self.scratch,
                out,
                &mut self.overlap[ear],
                &mut self.real_scratch,
            );
        }
        self.slot = (self.slot + 1) % bank.partitions;
    }
}
