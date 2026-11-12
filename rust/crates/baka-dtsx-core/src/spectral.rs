//! ACE spectral entropy decoding for 48 kHz / 1024-sample substreams.
//! The signed pulse lattice is an integer intermediate, not an MDCT spectrum:
//! [`PulseReconstruction`] adds gains and reconditioning. Hole filling and
//! TF/MS transforms still remain separate from these pulse intermediates.
use crate::allocation_tables::BAND_SIZES;
use crate::bits::Bits;
use crate::spectral_tables::{LOG_BAND_SIZE_Q4, MAX_BITS};
use crate::{AllocationFrame, CodingMode, FullBandError, FullBandPrefix, LognormRefinement};

mod beta;
mod hole_fill;
mod normalized;
mod pulse;
mod reconstruction;
mod temporal;
mod temporal_tables;
mod transform;
pub use beta::SplitRatio;
pub use normalized::{HoleFillCounts, NormalizedSpectrum};
pub use temporal::{TemporalHistory, TemporalHoleFill, TemporalSpectrum};
mod energy_scaling;
pub use energy_scaling::EnergyScaledSpectrum;
pub use reconstruction::{PulseReconstruction, PulseReconstructionEvent};

/// Optional bounded observations. Callbacks can see partial events on failure;
/// only a successful frame may be committed to decoder history.
#[derive(Debug)]
pub enum SpectralEvent<'a> {
    Band {
        band: u8,
        channel: u8,
        length: u16,
        allocated: u32,
        remaining: u32,
        blocks: u8,
        start_bit: usize,
    },
    Ratio(SplitRatio),
    K {
        length: u16,
        allocated: u32,
        remaining: u32,
        high_resolution: bool,
        pulses: u16,
    },
    Pulses {
        blocks: u8,
        k: u16,
        start_bit: usize,
        end_bit: usize,
        values: &'a [i16],
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpectralFrame {
    /// Signed pulses in partition order. The two planes contain LR or MS
    /// components according to AllocationFrame::stereo, before TF reshaping.
    pub pulses: [[i16; 1024]; 2],
    pub band_bits: [u32; 22],
    pub band_allocations: [u32; 22],
    pub late_reserved: [u8; 22],
    /// Only MS/MS-mono bands have a beta; other entries stay zero.
    pub stereo_beta_q11: [i32; 22],
    pub end_bit: usize,
}

impl SpectralFrame {
    pub fn read(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
    ) -> Result<Self, FullBandError> {
        Self::read_with_observer(
            prefix,
            payload,
            start_bit,
            allocation,
            fine_lognorms,
            |_| {},
        )
    }

    pub fn read_with_observer(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
        observe: impl FnMut(SpectralEvent<'_>),
    ) -> Result<Self, FullBandError> {
        Self::read_inner(
            prefix,
            payload,
            start_bit,
            allocation,
            fine_lognorms,
            observe,
            None,
        )
    }

    fn read_inner(
        prefix: &FullBandPrefix,
        payload: &[u8],
        start_bit: usize,
        allocation: &AllocationFrame,
        fine_lognorms: &[[i32; 22]; 2],
        mut observe: impl FnMut(SpectralEvent<'_>),
        reconstruction: Option<&mut reconstruction::Reconstructor<'_>>,
    ) -> Result<Self, FullBandError> {
        validate(prefix, payload, start_bit, allocation)?;
        let mut result = Self {
            pulses: [[0; 1024]; 2],
            band_bits: [0; 22],
            band_allocations: [0; 22],
            late_reserved: [0; 22],
            stereo_beta_q11: [0; 22],
            end_bit: start_bit,
        };
        if prefix.coding_mode == CodingMode::Silent {
            return Ok(result);
        }
        let mut decoder = Reader {
            bits: Bits::new(payload, start_bit),
            hard_end: payload.len() * 8,
            prefix,
            output: &mut result,
            observe: &mut observe,
            reconstruction,
        };
        let mut balance = i64::from(allocation.unallocated_bits);
        let mut saved = 0_usize;
        let mut previous_beta = 32767;
        let mut offset = 0;
        for (band, &size) in BAND_SIZES[..usize::from(prefix.effective_bands)]
            .iter()
            .enumerate()
        {
            let before = decoder.bits.position;
            decoder.hard_end = payload.len() * 8 - saved;
            let remaining = decoder.remaining()?;
            let requested = if band < usize::from(allocation.coded_bands) {
                (i64::from(allocation.spectral_bits[band])
                    + running_balance(balance, usize::from(allocation.coded_bands) - band))
                .clamp(0, i64::from(remaining)) as u32
            } else {
                0
            };
            decoder.output.band_allocations[band] = requested;
            let n = size as usize;
            if let Some(rebuilder) = &mut decoder.reconstruction
                && let Some(context) = &mut rebuilder.normalized
            {
                context.begin_band(
                    hole_fill::Band {
                        index: band,
                        offset,
                        length: n,
                        stereo: allocation.stereo[band],
                        base_blocks: if prefix.short_mdct { 8 } else { 1 },
                        change: prefix.tf_changes[band],
                        reconditioning: prefix.reconditioning,
                        requested,
                        last: band + 1 == usize::from(prefix.effective_bands),
                    },
                    fine_lognorms,
                )?;
            }
            match allocation.stereo[band] {
                0 => decoder.mono(band, 0, offset, n, requested)?,
                2 => {
                    let [left, right] = lr_allocation(
                        prefix.coding_mode,
                        allocation,
                        fine_lognorms,
                        band,
                        requested,
                    );
                    decoder.mono(band, 0, offset, n, left)?;
                    decoder.mono(band, 1, offset, n, right)?;
                }
                1 | 3 => {
                    let (beta, delta, spent, norms) = if requested == 0 {
                        (
                            previous_beta,
                            beta::delta(previous_beta, n as u16),
                            0,
                            if decoder.reconstruction.is_some() {
                                reconstruction::split_norms(previous_beta)?
                            } else {
                                [0.0; 2]
                            },
                        )
                    } else {
                        let (ratio, norms) = decoder.ratio(SplitRatio {
                            left_size: n as u16,
                            right_size: n as u16,
                            log_size_q4: LOG_BAND_SIZE_Q4[band] + 16,
                            blocks: if prefix.short_mdct { 8 } else { 1 },
                            allocated: requested,
                            stereo: true,
                            force_mono: allocation.stereo[band] == 1,
                            beta_q11: 0,
                            allocation_delta: 0,
                            start_bit: 0,
                            end_bit: 0,
                        })?;
                        (
                            ratio.beta_q11,
                            ratio.allocation_delta,
                            (ratio.end_bit - ratio.start_bit) as u32,
                            norms,
                        )
                    };
                    previous_beta = beta;
                    decoder.output.stereo_beta_q11[band] = beta;
                    if let Some(rebuilder) = &mut decoder.reconstruction {
                        rebuilder.output.stereo_norms[band] = norms;
                    }
                    let shares = split_budget(requested, spent, delta)?;
                    let first = usize::from(shares[0] < shares[1]);
                    let before = decoder.bits.position;
                    decoder.mono(band, first, offset, n, shares[first])?;
                    let spent = (decoder.bits.position - before) as u32;
                    let extra = surplus(shares[first], spent, beta, first);
                    decoder.mono(band, 1 - first, offset, n, shares[1 - first] + extra)?;
                }
                _ => return Err(FullBandError::Invalid("spectral stereo code")),
            }
            if let Some(rebuilder) = &mut decoder.reconstruction
                && let Some(context) = &mut rebuilder.normalized
            {
                context.finish_band(rebuilder.output, fine_lognorms)?;
            }
            let spent = (decoder.bits.position - before) as u32;
            decoder.output.band_bits[band] = spent;
            balance += i64::from(allocation.spectral_bits[band]) - i64::from(spent);
            if prefix.high_resolution
                && spent < requested
                && balance >= i64::from(prefix.effective_channels)
            {
                decoder.output.late_reserved[band] = 1;
                balance -= i64::from(prefix.effective_channels);
                saved += usize::from(prefix.effective_channels);
            }
            offset += n;
        }
        decoder.output.end_bit = decoder.bits.position;
        Ok(result)
    }

    /// Allocate and read late refinement using only actual spectral consumption
    /// and bit reservations from the current frame.
    pub fn read_late_refinement(
        &self,
        prefix: &FullBandPrefix,
        payload: &[u8],
        first_widths: &[u8; 22],
    ) -> Result<LognormRefinement, FullBandError> {
        let widths = self.late_widths(prefix, payload.len(), first_widths)?;
        LognormRefinement::read(prefix, payload, self.end_bit, widths)
    }

    pub fn late_widths(
        &self,
        prefix: &FullBandPrefix,
        payload_bytes: usize,
        first_widths: &[u8; 22],
    ) -> Result<[u8; 22], FullBandError> {
        prefix.validate()?;
        if payload_bytes > 65535
            || self.end_bit > payload_bytes * 8
            || first_widths.iter().any(|&v| v > 8)
            || self.late_reserved.iter().any(|&v| v > 1)
        {
            return Err(FullBandError::Invalid("late refinement bounds"));
        }
        let mut widths = [0; 22];
        if prefix.coding_mode == CodingMode::Silent {
            return Ok(widths);
        }
        let bands = usize::from(prefix.effective_bands);
        // Work in per-channel bits, discarding the unusable final stereo bit.
        let mut remaining =
            (payload_bytes * 8 - self.end_bit) / usize::from(prefix.effective_channels);
        for band in 0..bands {
            if first_widths[band] < 8 {
                widths[band] = self.late_reserved[band];
                remaining = remaining
                    .checked_sub(usize::from(widths[band]))
                    .ok_or(FullBandError::Invalid("late reservations exceed budget"))?;
            }
        }
        // First prefer bands without a reservation. Subsequent passes visit
        // every eligible band. At most eight additional bits can be assigned.
        for pass in 0..9 {
            let before = remaining;
            for band in 0..bands {
                if remaining == 0 {
                    return Ok(widths);
                }
                if widths[band] + first_widths[band] < 8
                    && (pass != 0 || self.late_reserved[band] == 0)
                {
                    widths[band] += 1;
                    remaining -= 1;
                }
            }
            if pass != 0 && before == remaining {
                break;
            }
        }
        Ok(widths)
    }
}

fn validate(
    p: &FullBandPrefix,
    payload: &[u8],
    start: usize,
    a: &AllocationFrame,
) -> Result<(), FullBandError> {
    p.validate()?;
    if payload.len() > 65535
        || start > payload.len() * 8
        || !matches!(p.effective_bands, 17 | 19 | 21 | 22)
        || a.end_bit > start
        || a.end_bit < p.prefix_bits
        || a.coded_bands > p.effective_bands
        || a.first_widths.iter().any(|&v| v > 8)
        || a.lr_regions.iter().any(|&v| v > 4)
        || p.reconditioning > 3
    {
        return Err(FullBandError::Invalid("spectral input bounds"));
    }
    if p.coding_mode == CodingMode::Silent {
        return Ok(());
    }
    let bands = usize::from(p.effective_bands);
    let fine_bits: usize = a.first_widths[..bands]
        .iter()
        .map(|&v| usize::from(v))
        .sum::<usize>()
        * usize::from(p.effective_channels);
    let spectral_bits: u64 = a.spectral_bits[..bands].iter().map(|&v| u64::from(v)).sum();
    if start != a.end_bit + fine_bits
        || spectral_bits + u64::from(a.unallocated_bits) != (payload.len() * 8 - start) as u64
    {
        return Err(FullBandError::Invalid("spectral allocation budget"));
    }
    for (band, &size) in BAND_SIZES.iter().enumerate().take(bands) {
        let base = if p.short_mdct { 3 } else { 0 };
        let blocks = base + i32::from(p.tf_changes[band]);
        let max = if band < 8 { 3 } else { 4 };
        let stereo = a.stereo[band];
        if !(0..=max).contains(&blocks)
            || (1 << blocks) > size
            || (p.channels == 1 && stereo != 0)
            || (p.channels == 2 && !(1..=3).contains(&stereo))
            || (p.channels == 2
                && matches!(p.coding_mode, CodingMode::LeftOnly | CodingMode::RightOnly)
                && stereo != 2)
        {
            return Err(FullBandError::Invalid("spectral band parameters"));
        }
    }
    Ok(())
}

fn running_balance(balance: i64, remaining_bands: usize) -> i64 {
    if remaining_bands > 4 {
        balance.signum() * ((balance.abs() * 7) >> 5)
    } else {
        balance / remaining_bands as i64
    }
}

fn lr_allocation(
    mode: CodingMode,
    a: &AllocationFrame,
    fine: &[[i32; 22]; 2],
    band: usize,
    bits: u32,
) -> [u32; 2] {
    match mode {
        CodingMode::LeftOnly => return [bits, 0],
        CodingMode::RightOnly => return [0, bits],
        _ => {}
    }
    let region = usize::from(band >= 4) + usize::from(band >= 12);
    let mode = a.lr_regions[region];
    let factor = [16, 19, 19, 24, 24][usize::from(mode)];
    let major = (bits * factor + 16) >> 5;
    if mode == 1 || mode == 3 || (mode == 0 && fine[0][band] >= fine[1][band]) {
        [major, bits - major]
    } else {
        [bits - major, major]
    }
}

fn split_budget(bits: u32, spent: u32, delta: i32) -> Result<[u32; 2], FullBandError> {
    let bits = bits
        .checked_sub(spent)
        .ok_or(FullBandError::Invalid("split ratio exceeds allocation"))?;
    let left = ((i64::from(bits) + 1 - i64::from(delta)) >> 1).clamp(0, i64::from(bits)) as u32;
    Ok([left, bits - left])
}

fn surplus(allocated: u32, spent: u32, beta: i32, first: usize) -> u32 {
    if (first == 0 && beta == 32767) || (first == 1 && beta == -32767) {
        0
    } else {
        allocated.saturating_sub(spent).saturating_sub(3)
    }
}

struct Reader<'a, 'b, 'c, 'd, F> {
    bits: Bits<'a>,
    hard_end: usize,
    prefix: &'b FullBandPrefix,
    output: &'b mut SpectralFrame,
    observe: &'b mut F,
    reconstruction: Option<&'c mut reconstruction::Reconstructor<'d>>,
}

#[derive(Clone, Copy)]
struct Partition {
    channel: usize,
    offset: usize,
    length: usize,
    blocks: u8,
    depth_left: i8,
    log_size_q4: i32,
    gain: f32,
    fill: bool,
}

impl<F: FnMut(SpectralEvent<'_>)> Reader<'_, '_, '_, '_, F> {
    fn remaining(&self) -> Result<u32, FullBandError> {
        self.hard_end
            .checked_sub(self.bits.position)
            .map(|v| v as u32)
            .ok_or(FullBandError::Invalid("spectral hard bit budget"))
    }

    fn ratio(&mut self, ratio: SplitRatio) -> Result<(SplitRatio, [f32; 2]), FullBandError> {
        let result = ratio.read(&mut self.bits)?;
        self.remaining()?;
        (self.observe)(SpectralEvent::Ratio(result));
        let norms = if let Some(rebuilder) = &mut self.reconstruction {
            let norms = result.norms()?;
            (rebuilder.observe)(PulseReconstructionEvent::Ratio {
                ratio: result,
                norms,
            });
            norms
        } else {
            [1.0; 2]
        };
        Ok((result, norms))
    }

    fn mono(
        &mut self,
        band: usize,
        channel: usize,
        offset: usize,
        length: usize,
        allocated: u32,
    ) -> Result<(), FullBandError> {
        let base = if self.prefix.short_mdct { 3 } else { 0 };
        let blocks = 1 << (base + i32::from(self.prefix.tf_changes[band]));
        let remaining = self.remaining()?;
        (self.observe)(SpectralEvent::Band {
            band: band as u8,
            channel: channel as u8,
            length: length as u16,
            allocated,
            remaining,
            blocks,
            start_bit: self.bits.position,
        });
        let mut fill = true;
        if let Some(rebuilder) = &mut self.reconstruction
            && let Some(context) = &mut rebuilder.normalized
        {
            context.begin_channel(channel);
            fill = context.root_fill_allowed();
        }
        self.partition(
            Partition {
                channel,
                offset,
                length,
                blocks,
                depth_left: 3 + i8::from(self.prefix.high_resolution),
                log_size_q4: LOG_BAND_SIZE_Q4[band],
                gain: 1.0,
                fill,
            },
            allocated,
        )?;
        if let Some(rebuilder) = &mut self.reconstruction
            && let Some(context) = &rebuilder.normalized
        {
            context.finish_channel(channel, &mut rebuilder.output.vectors);
        }
        Ok(())
    }

    fn partition(&mut self, p: Partition, allocated: u32) -> Result<(), FullBandError> {
        let remaining = self.remaining()?;
        let allocated = allocated.min(remaining);
        let threshold = if !self.prefix.high_resolution && p.length < 7 {
            pulse::LOWRES_MAX_BITS[p.length - 2]
        } else {
            MAX_BITS[p.length - 2]
        };
        if p.length > 3 && p.depth_left >= 0 && allocated > u32::from(threshold) {
            let left = p.length.div_ceil(2);
            let right = p.length - left;
            let (ratio, norms) = self.ratio(SplitRatio {
                left_size: left as u16,
                right_size: right as u16,
                log_size_q4: p.log_size_q4,
                blocks: p.blocks,
                allocated,
                stereo: false,
                force_mono: false,
                beta_q11: 0,
                allocation_delta: 0,
                start_bit: 0,
                end_bit: 0,
            })?;
            let shares = split_budget(
                allocated,
                (ratio.end_bit - ratio.start_bit) as u32,
                ratio.allocation_delta,
            )?;
            let first = usize::from(shares[0] < shares[1]);
            let child = |side| Partition {
                offset: p.offset + if side == 0 { 0 } else { left },
                length: if side == 0 { left } else { right },
                blocks: p.blocks.div_ceil(2),
                depth_left: p.depth_left - 1,
                log_size_q4: p.log_size_q4 - 16,
                gain: p.gain * norms[side],
                fill: p.fill
                    && if side == 0 {
                        ratio.beta_q11 != -32767
                    } else {
                        ratio.beta_q11 != 32767
                    },
                ..p
            };
            let start = self.bits.position;
            self.partition(child(first), shares[first])?;
            let extra = surplus(
                shares[first],
                (self.bits.position - start) as u32,
                ratio.beta_q11,
                first,
            );
            self.partition(child(1 - first), shares[1 - first] + extra)?;
        } else {
            let k = pulse::select_k(p.length, allocated, remaining, self.prefix.high_resolution);
            (self.observe)(SpectralEvent::K {
                length: p.length as u16,
                allocated,
                remaining,
                high_resolution: self.prefix.high_resolution,
                pulses: k,
            });
            if k != 0 {
                let start = self.bits.position;
                let vector = &mut self.output.pulses[p.channel][p.offset..p.offset + p.length];
                pulse::read_pulses(&mut self.bits, k, vector)?;
                if self.bits.position > self.hard_end {
                    return Err(FullBandError::Invalid("spectral pulse exceeds budget"));
                }
                (self.observe)(SpectralEvent::Pulses {
                    blocks: p.blocks,
                    k,
                    start_bit: start,
                    end_bit: self.bits.position,
                    values: vector,
                });
                if let Some(rebuilder) = &mut self.reconstruction {
                    rebuilder.partition(p, k, self.prefix.reconditioning, vector);
                }
            } else if let Some(rebuilder) = &mut self.reconstruction
                && let Some(context) = &mut rebuilder.normalized
            {
                context.zero_partition(
                    p,
                    &mut rebuilder.output.vectors[p.channel][p.offset..p.offset + p.length],
                )?;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
