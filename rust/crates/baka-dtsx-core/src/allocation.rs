//! ACE bit allocation for 48 kHz / 1024-sample mono and stereo substreams.
use crate::allocation_tables::*;
use crate::bits::Bits;
use crate::fullband::{golomb, limited, negative_map, unary, uniform};
use crate::{CodingMode, FullBandError, FullBandPrefix};

mod foundation;

// Q10 masking slopes for unmasked band levels.
const MASK_FORWARD: [i32; 21] = [
    1280, 1216, 1216, 1216, 1280, 1600, 1408, 2112, 1280, 1408, 2048, 1216, 1216, 1216, 1792, 1216,
    1600, 1280, 1216, 704, 1536,
];
const MASK_BACKWARD: [i32; 21] = [
    1792, 1536, 1728, 1792, 1920, 2112, 1920, 2624, 1920, 1792, 2560, 1792, 1792, 1792, 2304, 1792,
    2112, 2048, 1920, 1088, 2048,
];

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AllocationFrame {
    /// None for silence or no spectrally coded bands.
    pub model: Option<u8>,
    pub model_parameter: i8,
    pub coded_bands: u8,
    pub ms_mono_bands: u8,
    /// 0 mono, 1 mid/side mono, 2 left/right, 3 mid/side.
    pub stereo: [u8; 22],
    pub lr_regions: [u8; 3],
    pub first_widths: [u8; 22],
    pub spectral_bits: [u16; 22],
    /// Allocation history before subtracting the first refinement budget.
    pub raw_allocation: [u16; 22],
    pub unallocated_bits: u32,
    pub end_bit: usize,
}

#[derive(Debug, Clone)]
struct History {
    channels: u8,
    bands: u8,
    coded: u8,
    ms_mono: u8,
    parameter: i8,
    guaranteed: u8,
    allocation: [u16; 22],
}

/// One instance per full-band substream. No network access or allocation during parsing.
/// Success validates allocation fields only; a later spectral failure requires
/// the owning decoder to roll back/reset this parser with the rest of the frame.
#[derive(Debug, Clone, Default)]
pub struct AllocationParser {
    history: Option<History>,
}

#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(History {
    channels,
    bands,
    coded,
    ms_mono,
    parameter,
    guaranteed,
    allocation,
});
#[cfg(feature = "seek-research")]
crate::capture_eq::fields!(AllocationParser { history });

impl AllocationParser {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn reset(&mut self) {
        self.history = None;
    }

    pub fn parse(
        &mut self,
        prefix: &FullBandPrefix,
        payload: &[u8],
        primary: &[[i32; 22]; 2],
    ) -> Result<AllocationFrame, FullBandError> {
        match parse(prefix, payload, primary, self.history.as_ref()) {
            Ok((frame, history)) => {
                self.history = Some(history);
                Ok(frame)
            }
            Err(error) => {
                if !matches!(error, FullBandError::NeedMoreData { .. }) {
                    self.reset();
                }
                Err(error)
            }
        }
    }
}

struct Limits {
    maximum: [i32; 22],
    step: [i32; 22],
    channels: i32,
    bands: usize,
}
impl Limits {
    fn new(p: &FullBandPrefix) -> Self {
        let channels = i32::from(p.effective_channels);
        Self {
            maximum: std::array::from_fn(|i| {
                MONO_MAX[i] * channels + if channels == 2 { BAND_SIZES[i] } else { 0 }
            }),
            step: std::array::from_fn(|i| (BAND_SIZES[i] * channels / 8).max(6)),
            channels,
            bands: usize::from(p.effective_bands),
        }
    }
}

fn parse(
    p: &FullBandPrefix,
    payload: &[u8],
    primary: &[[i32; 22]; 2],
    prior: Option<&History>,
) -> Result<(AllocationFrame, History), FullBandError> {
    p.validate()?;
    if !matches!(p.effective_bands, 17 | 19 | 21 | 22)
        || payload.len() > 65535
        || p.prefix_bits > 65535 * 8
    {
        return Err(FullBandError::Invalid("allocation input bounds"));
    }
    if p.prefix_bits > payload.len() * 8 {
        return Err(FullBandError::NeedMoreData {
            minimum_bytes: p.prefix_bits.div_ceil(8),
        });
    }
    let mut history = if p.is_sync {
        History {
            channels: p.channels,
            bands: p.effective_bands,
            coded: p.effective_bands,
            ms_mono: 0,
            parameter: 0,
            guaranteed: p.channels,
            allocation: [u16::from(p.channels); 22],
        }
    } else {
        prior
            .filter(|h| h.channels == p.channels && h.bands == p.effective_bands)
            .ok_or(FullBandError::NeedRandomAccess)?
            .clone()
    };
    let mut result = AllocationFrame {
        model: None,
        model_parameter: 0,
        coded_bands: 0,
        ms_mono_bands: 0,
        stereo: [0; 22],
        lr_regions: [0; 3],
        first_widths: [0; 22],
        spectral_bits: [0; 22],
        raw_allocation: [0; 22],
        unallocated_bits: 0,
        end_bit: p.prefix_bits,
    };
    if p.coding_mode == CodingMode::Silent {
        return Ok((result, history));
    }
    let limits = Limits::new(p);
    let mut bits = Bits::new(payload, p.prefix_bits);
    let noncoded = band_count(
        &mut bits,
        p.is_sync,
        p.effective_bands,
        p.effective_bands - history.coded,
    )?;
    result.coded_bands = p.effective_bands - noncoded;
    let coded = usize::from(result.coded_bands);
    let mut raw = [limits.channels; 22];
    let mut parameter;
    if coded == 0 {
        // This branch uses the physical stream channel count, even when only
        // one side is effective; the subsequent refinement divides by the
        // effective count. The ordinary model curves use the effective count.
        raw.fill(i32::from(p.channels));
        result.stereo[..limits.bands].fill(if p.channels == 1 { 0 } else { 2 });
        parameter = 0;
    } else {
        if p.channels == 2 && p.coding_mode == CodingMode::Full {
            history.ms_mono = band_count(&mut bits, p.is_sync, p.effective_bands, history.ms_mono)?;
            stereo(&mut bits, &limits, history.ms_mono, &mut result)?;
        } else {
            result.stereo[..limits.bands].fill(if p.channels == 1 { 0 } else { 2 });
        }
        let model = uniform(&mut bits, 6)? as u8;
        result.model = Some(model);
        parameter = if model < 4 {
            model_parameter(&mut bits, p.is_sync, history.parameter)?
        } else {
            0
        };
        let mut adjustments = if matches!(model, 1 | 4 | 5) {
            [0; 22]
        } else {
            adjustments(p, primary, &limits, payload.len() * 8)?
        };
        match model {
            0..=2 => {
                let head = if model == 0 {
                    if bits.read(1)? != 0 {
                        0
                    } else {
                        uniform(&mut bits, p.effective_bands.into())? + 1
                    }
                } else {
                    uniform(&mut bits, u32::from(p.effective_bands) + 1)?
                };
                for (band, value) in adjustments.iter_mut().enumerate().take(limits.bands) {
                    if model == 2 && *value > limits.step[band] {
                        *value -= limits.step[band];
                    }
                    if band < head as usize {
                        let max_steps =
                            (limits.maximum[band] + limits.step[band] / 2) / limits.step[band];
                        *value +=
                            unary(&mut bits, max_steps as u32 + 1)? as i32 * limits.step[band];
                    }
                }
                raw = search(
                    &limits,
                    coded,
                    parameter,
                    (payload.len() * 8).saturating_sub(bits.position) as i32,
                    &adjustments,
                );
            }
            3 => {
                let cost: i32 = (0..coded)
                    .map(|b| 1 + (adjustments[b] + limits.step[b] / 2) / limits.step[b])
                    .sum();
                let available = payload.len() as i32 * 8 - bits.position as i32 - cost;
                if available < 0 {
                    return Err(FullBandError::Invalid("allocation estimate exceeds budget"));
                }
                let reference = search(&limits, coded, parameter, available, &adjustments);
                raw = diff(
                    &mut bits,
                    &limits,
                    coded,
                    coded,
                    limits.channels,
                    &reference,
                )?;
            }
            4 => {
                let reference = history.allocation.map(i32::from);
                raw = diff(
                    &mut bits,
                    &limits,
                    coded,
                    history.coded.into(),
                    history.guaranteed.into(),
                    &reference,
                )?;
            }
            5 => {
                (raw, parameter) = foundation::decode(
                    &mut bits,
                    &limits,
                    coded,
                    p.is_sync,
                    history.parameter,
                    payload.len() * 8,
                )?;
            }
            _ => unreachable!(),
        }
        history.allocation = raw.map(|v| v as u16);
    }
    result.raw_allocation = raw.map(|v| v as u16);
    result.model_parameter = parameter;
    result.ms_mono_bands = history.ms_mono;
    refine(&limits, coded, &mut raw, &mut result.first_widths);
    let allocated: i32 = (0..limits.bands)
        .map(|b| raw[b] + limits.channels * i32::from(result.first_widths[b]))
        .sum();
    let remaining = payload.len() as i32 * 8 - bits.position as i32 - allocated;
    if remaining < 0 {
        return Err(FullBandError::Invalid("allocation exceeds payload"));
    }
    result.spectral_bits = raw.map(|v| v as u16);
    result.unallocated_bits = remaining as u32;
    result.end_bit = bits.position;
    history.parameter = parameter;
    history.coded = result.coded_bands;
    history.guaranteed = p.effective_channels;
    Ok((result, history))
}

fn band_count(
    bits: &mut Bits<'_>,
    sync: bool,
    bands: u8,
    previous: u8,
) -> Result<u8, FullBandError> {
    let alphabet = u32::from(bands) + 1;
    Ok(if sync {
        uniform(bits, alphabet)? as u8
    } else {
        (i32::from(previous) + negative_map(limited(bits, alphabet, 0, 7)?))
            .rem_euclid(alphabet as i32) as u8
    })
}

fn stereo(
    bits: &mut Bits<'_>,
    limits: &Limits,
    ms_mono: u8,
    out: &mut AllocationFrame,
) -> Result<(), FullBandError> {
    let both = limits.bands - usize::from(ms_mono);
    out.stereo[both..limits.bands].fill(1);
    if bits.read(1)? != 0 {
        out.stereo[..both].fill(2 + bits.read(1)? as u8);
    } else {
        for flag in &mut out.stereo[..both] {
            *flag = 2 + bits.read(1)? as u8;
        }
    }
    if out.stereo[..both].contains(&2) && bits.read(1)? == 0 {
        for (region, (start, end)) in [(0, 4), (4, 12), (12, limits.bands)]
            .into_iter()
            .enumerate()
        {
            if start < both && out.stereo[start..end].contains(&2) {
                out.lr_regions[region] = if bits.read(1)? != 0 {
                    0
                } else {
                    uniform(bits, 4)? as u8 + 1
                };
            }
        }
    }
    Ok(())
}

fn centered(alphabet: u32, center: u32, value: u32) -> u32 {
    if center > (alphabet - 1) / 2 {
        return alphabet - 1 - centered(alphabet, alphabet - 1 - center, value);
    }
    if value > 2 * center {
        value
    } else if value & 1 == 0 {
        center - value / 2
    } else {
        center + value.div_ceil(2)
    }
}

fn model_parameter(bits: &mut Bits<'_>, sync: bool, previous: i8) -> Result<i8, FullBandError> {
    let value = if sync {
        uniform(bits, 21)?
    } else {
        centered(21, (i32::from(previous) + 10) as u32, unary(bits, 21)?)
    };
    Ok(value as i8 - 10)
}

fn adjustments(
    p: &FullBandPrefix,
    primary: &[[i32; 22]; 2],
    l: &Limits,
    total: usize,
) -> Result<[i32; 22], FullBandError> {
    let mut values = [[0_i64; 22]; 2];
    let mut masked = values;
    for ch in 0..usize::from(p.channels) {
        for (band, &mean) in MEAN_Q10.iter().enumerate() {
            values[ch][band] = if primary[ch][band] == -32768 {
                -32768
            } else {
                i64::from(
                    primary[ch][band]
                        .checked_add(mean)
                        .ok_or(FullBandError::Invalid("allocation energy overflow"))?,
                )
            };
        }
        masked[ch][0] = values[ch][0];
        let mut last_rise = 0;
        for band in 1..l.bands {
            masked[ch][band] =
                values[ch][band].min(masked[ch][band - 1] + i64::from(MASK_FORWARD[band - 1]));
            if values[ch][band] > values[ch][band - 1] + 512 {
                last_rise = band;
            }
        }
        for band in (0..last_rise).rev() {
            masked[ch][band] =
                masked[ch][band].min(masked[ch][band + 1] + i64::from(MASK_BACKWARD[band]));
        }
    }
    let mut result = [0; 22];
    for (band, result) in result.iter_mut().enumerate().take(l.bands) {
        let mut level = if l.channels == 2 {
            let right = masked[1][band].max(masked[0][band] - 4096);
            let left = masked[0][band].max(right - 4096);
            ((values[0][band] - left).max(0) + (values[1][band] - right).max(0)) >> 1
        } else {
            let ch = usize::from(p.first_effective_channel);
            (values[ch][band] - masked[ch][band]).max(0)
        };
        if !p.short_mdct {
            level >>= 1;
        }
        if band < 8 {
            level *= 2;
        }
        if band >= if l.bands > 19 { 12 } else { 11 } {
            level >>= 1;
        }
        if band >= 17 {
            level = (level * 3) >> 2;
        }
        *result = ((level.min(4096) * i64::from(BAND_SIZES[band] * l.channels)) >> 10)
            .min(i64::from(l.maximum[band])) as i32;
    }
    let sum: i32 = result.iter().sum();
    let cap = total.saturating_sub(60) as i32 / 2;
    if sum > cap {
        for value in &mut result {
            *value = *value * cap / sum;
        }
    }
    Ok(result)
}

fn curve(
    l: &Limits,
    coded: usize,
    parameter: i8,
    initial: i32,
    adjustments: &[i32; 22],
) -> [i32; 22] {
    let mut out = [l.channels; 22];
    for band in 0..coded {
        let per_bin = (initial
            - band as i32 * (162 + i32::from(parameter) * 8)
            - if band >= 20 { 1024 } else { 0 })
        .max(0);
        let per_band = ((BAND_SIZES[band] * l.channels * per_bin) >> 10)
            + if initial > 0 { adjustments[band] } else { 0 };
        out[band] = per_band.clamp(l.channels, l.maximum[band]);
    }
    let last = (0..coded).rev().find(|&b| out[b] >= VQ_MIN[b]);
    for band in 0..coded {
        out[band] = if last.is_some_and(|last| band <= last) {
            out[band].max(VQ_MIN[band])
        } else {
            l.channels
        };
    }
    out
}

fn search(
    l: &Limits,
    coded: usize,
    parameter: i8,
    budget: i32,
    adjustments: &[i32; 22],
) -> [i32; 22] {
    let (mut low, mut high) = (0, 8192);
    for _ in 0..13 {
        let mid = (low + high) / 2;
        let total: i32 = curve(l, coded, parameter, mid, adjustments)[..l.bands]
            .iter()
            .sum();
        if total > budget {
            high = mid;
        } else {
            low = mid;
        }
    }
    curve(l, coded, parameter, low, adjustments)
}

fn diff(
    bits: &mut Bits<'_>,
    l: &Limits,
    coded: usize,
    previous_coded: usize,
    previous_minimum: i32,
    reference: &[i32; 22],
) -> Result<[i32; 22], FullBandError> {
    let mut bases = [0; 22];
    let mut lower = [0; 22];
    let mut alphabet = [0; 22];
    for band in 0..coded {
        let maximum = l.maximum[band] - l.channels;
        bases[band] = if band < previous_coded {
            (reference[band] - previous_minimum).clamp(0, maximum)
        } else {
            0
        };
        lower[band] = (bases[band] + l.step[band] - 1) / l.step[band];
        alphabet[band] =
            lower[band] + (maximum - bases[band] + l.step[band] - 1) / l.step[band] + 1;
    }
    let max_alpha = alphabet[..coded].iter().copied().max().unwrap_or(1) as u32;
    let k = unary(bits, 32 - (max_alpha - 1).leading_zeros())? as u8;
    let mut out = [0; 22];
    for band in 0..coded {
        let a = alphabet[band] as u32;
        let symbol = golomb(bits, a, k)?;
        let delta = centered(a, lower[band] as u32, symbol) as i32 - lower[band];
        out[band] = (bases[band] + l.step[band] * delta).clamp(0, l.maximum[band] - l.channels);
    }
    for value in &mut out[..l.bands] {
        *value += l.channels;
    }
    Ok(out)
}

fn refine(l: &Limits, coded: usize, allocation: &mut [i32; 22], widths: &mut [u8; 22]) {
    let mut carry = 0;
    for band in 0..coded {
        let total = allocation[band] + carry;
        let available = total.min(l.maximum[band]);
        carry = total - available;
        let bins = BAND_SIZES[band] * l.channels;
        let mut tentative = available * 1024 + bins * REFINEMENT_DELTA_Q10[band];
        if tentative < bins * 3072 {
            let multiplier = if tentative < bins * 2048 { 2 } else { 1 };
            tentative += bins * REFINEMENT_BOOST_Q10[band] * multiplier;
        }
        let refinement = ((tentative + bins * 512) / (bins * 1024))
            .max(0)
            .min(available / l.channels)
            .min(8);
        allocation[band] = available - refinement * l.channels;
        let extra = (carry / l.channels).min(8 - refinement);
        widths[band] = (refinement + extra) as u8;
        carry -= extra * l.channels;
    }
    for band in coded..l.bands {
        widths[band] = (allocation[band] / l.channels) as u8;
        allocation[band] = 0;
    }
}

#[cfg(test)]
mod tests;
