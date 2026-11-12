use super::*;
use crate::LongTermParameters;

#[derive(Default)]
struct Writer(Vec<bool>);
impl Writer {
    fn uint(&mut self, value: u32, width: u32) {
        for bit in (0..width).rev() {
            self.0.push(value & (1 << bit) != 0);
        }
    }
    fn uniform(&mut self, value: u32, alphabet: u32) {
        let width = 32 - (alphabet - 1).leading_zeros();
        let gap = (1 << width) - alphabet;
        if value < gap {
            self.uint(value, width - 1);
        } else {
            self.uint(value + gap, width);
        }
    }
    fn unary(&mut self, value: u32, alphabet: u32) {
        for _ in 0..value {
            self.uint(0, 1);
        }
        if value + 1 < alphabet {
            self.uint(1, 1);
        }
    }
    fn bytes(&self, length: usize) -> Vec<u8> {
        let mut out = vec![0; length];
        for (index, &bit) in self.0.iter().enumerate() {
            out[index / 8] |= u8::from(bit) << (7 - index % 8);
        }
        out
    }
}

fn prefix(channels: u8) -> FullBandPrefix {
    FullBandPrefix {
        is_sync: true,
        coding_mode: CodingMode::Full,
        channels,
        effective_bands: 21,
        first_effective_channel: 0,
        effective_channels: channels,
        long_term: LongTermParameters::default(),
        high_resolution: false,
        short_mdct: false,
        spectral_hole_fill: false,
        temporal_hole_fill: false,
        lognorm_boost: 0,
        coarse_residuals: [[0; 22]; 2],
        tf_changes: [0; 22],
        reconditioning: 0,
        prefix_bits: 0,
    }
}

fn simple(p: &FullBandPrefix, model: u32) -> Writer {
    let mut w = Writer::default();
    if p.is_sync {
        w.uniform(0, u32::from(p.effective_bands) + 1);
    } else {
        w.unary(0, 8);
    }
    if p.channels == 2 && p.coding_mode == CodingMode::Full {
        if p.is_sync {
            w.uniform(0, u32::from(p.effective_bands) + 1);
        } else {
            w.unary(0, 8);
        }
        w.uint(3, 2); // All bands mid/side.
    }
    w.uniform(model, 6);
    if model < 4 {
        if p.is_sync {
            w.uniform(10, 21);
        } else {
            w.unary(0, 21);
        }
    }
    if model == 0 {
        w.uint(1, 1);
    }
    if model == 1 || model == 2 {
        w.uniform(0, u32::from(p.effective_bands) + 1);
    }
    if model == 3 || model == 4 {
        w.unary(0, 8); // k=0 has the same one-bit code for all alphabets >1.
        for band in 0..p.effective_bands {
            // Model 3's estimated description cost excludes the k field. A
            // negative first-band adjustment leaves room for that field.
            w.unary(2 * u32::from(model == 3 && band == 0), 128);
        }
    }
    if model == 5 {
        w.unary(0, 7);
        w.uint(0, 1); // Zero foundation.
        let l = Limits::new(p);
        let maximum = *l.maximum[..l.bands].iter().max().unwrap() - l.channels;
        w.uniform(0, 32 - (maximum as u32).leading_zeros());
        for _ in 0..p.effective_bands {
            w.unary(0, 128);
        }
    }
    w
}

#[test]
fn centered_mapping_is_bijective_at_every_supported_center() {
    assert_eq!(
        (0..7).map(|v| centered(7, 2, v)).collect::<Vec<_>>(),
        [2, 3, 1, 4, 0, 5, 6]
    );
    for alphabet in 1..=256 {
        for center in 0..alphabet {
            let mut seen = vec![false; alphabet as usize];
            for value in 0..alphabet {
                let mapped = centered(alphabet, center, value) as usize;
                assert!(mapped < seen.len() && !seen[mapped]);
                seen[mapped] = true;
            }
            assert_eq!(centered(alphabet, center, 0), center);
        }
    }
}

#[test]
fn public_curve_and_refinement_budget_golden_vectors() {
    let p = prefix(1);
    let l = Limits::new(&p);
    let mut allocation = curve(&l, 4, 0, 4096, &[0; 22]);
    assert_eq!(&allocation[..5], &[32, 30, 29, 28, 1]);
    assert_eq!(allocation[..21].iter().sum::<i32>(), 136);
    let before = allocation[..21].iter().sum::<i32>();
    let mut widths = [0; 22];
    refine(&l, 4, &mut allocation, &mut widths);
    assert_eq!(&widths[..5], &[3, 3, 3, 3, 1]);
    assert_eq!(&allocation[..5], &[29, 27, 26, 25, 0]);
    assert_eq!(
        before,
        allocation[..21].iter().sum::<i32>()
            + widths[..21].iter().map(|&v| i32::from(v)).sum::<i32>()
    );
    // Search keeps the largest representable curve below the target budget.
    for target in [21, 80, 500, 2000] {
        let a = search(&l, 21, -4, target, &[0; 22]);
        assert!(a[..21].iter().sum::<i32>() <= target);
        assert!(
            a.iter()
                .zip(l.maximum)
                .all(|(&v, max)| (1..=max).contains(&v))
        );
    }
    assert_eq!(Limits::new(&prefix(2)).maximum[0], 144);
    assert_eq!(Limits::new(&prefix(2)).step[20], 44);
}

#[test]
fn all_six_models_consume_synthetic_headers_and_preserve_budget() {
    for channels in [1, 2] {
        let p = prefix(channels);
        for model in 0..=5 {
            let w = simple(&p, model);
            let frame = AllocationParser::new()
                .parse(&p, &w.bytes(200), &[[0; 22]; 2])
                .unwrap_or_else(|e| panic!("channels={channels} model={model}: {e}"));
            assert_eq!(frame.model, Some(model as u8));
            assert_eq!(frame.end_bit, w.0.len());
            assert_eq!(frame.coded_bands, 21);
            assert_eq!(frame.model_parameter, 0);
            let spent: u32 = (0..21)
                .map(|b| {
                    u32::from(frame.spectral_bits[b])
                        + u32::from(channels) * u32::from(frame.first_widths[b])
                })
                .sum();
            assert_eq!(spent + frame.unallocated_bits + frame.end_bit as u32, 1600);
            if model >= 4 {
                assert_eq!(frame.first_widths[..11], [0; 11]);
                assert_eq!(frame.first_widths[11..21], [1; 10]);
                assert_eq!(frame.spectral_bits[..11], [u16::from(channels); 11]);
                assert_eq!(frame.spectral_bits[11..21], [0; 10]);
                assert_eq!(frame.raw_allocation[..21], [u16::from(channels); 21]);
            }
        }
    }
}

#[test]
fn stereo_regions_and_single_side_modes_have_distinct_fields() {
    let p = prefix(2);
    let mut w = Writer::default();
    w.uniform(0, 22);
    w.uniform(2, 22);
    w.uint(0, 1);
    for band in 0..19 {
        w.uint((band % 2) as u32, 1);
    }
    w.uint(0, 1); // Some LR regions are unequal.
    w.uint(1, 1); // First region is 50/50.
    w.uint(0, 1);
    w.uniform(3, 4); // Second region mode 4.
    w.uint(0, 1);
    w.uniform(1, 4); // Third region mode 2.
    w.uniform(1, 6);
    w.uniform(10, 21);
    w.uniform(0, 22);
    let a = AllocationParser::new()
        .parse(&p, &w.bytes(200), &[[0; 22]; 2])
        .unwrap();
    assert_eq!(a.lr_regions, [0, 4, 2]);
    assert_eq!(a.ms_mono_bands, 2);
    assert_eq!(&a.stereo[19..21], &[1, 1]);
    assert_eq!(a.end_bit, w.0.len());
    for (mode, first) in [(CodingMode::LeftOnly, 0), (CodingMode::RightOnly, 1)] {
        let mut p = p.clone();
        p.coding_mode = mode;
        p.first_effective_channel = first;
        p.effective_channels = 1;
        let w = simple(&p, 1);
        let a = AllocationParser::new()
            .parse(&p, &w.bytes(100), &[[0; 22]; 2])
            .unwrap();
        assert_eq!(a.stereo[..21], [2; 21]);
        assert_eq!(a.end_bit, w.0.len());
        let mut uncoded = Writer::default();
        uncoded.uniform(21, 22);
        let a = AllocationParser::new()
            .parse(&p, &uncoded.bytes(100), &[[0; 22]; 2])
            .unwrap();
        assert_eq!(a.coded_bands, 0);
        assert_eq!(a.first_widths[..21], [2; 21]);
    }
}

#[test]
fn history_truncation_reset_silence_and_no_coded_bands() {
    let mut p = prefix(1);
    let mut parser = AllocationParser::new();
    let sync = simple(&p, 4).bytes(100);
    parser.parse(&p, &sync, &[[0; 22]; 2]).unwrap();
    p.is_sync = false;
    let data = simple(&p, 4).bytes(100);
    let mut reference = parser.clone();
    let mut bad = p.clone();
    bad.prefix_bits = 801;
    assert!(matches!(
        parser.parse(&bad, &data, &[[0; 22]; 2]),
        Err(FullBandError::NeedMoreData { .. })
    ));
    assert_eq!(
        parser.parse(&p, &data, &[[0; 22]; 2]),
        reference.parse(&p, &data, &[[0; 22]; 2])
    );
    let mut silent = p.clone();
    silent.coding_mode = CodingMode::Silent;
    let a = parser.parse(&silent, &[], &[[0; 22]; 2]).unwrap();
    assert_eq!(a.model, None);
    assert_eq!(a.first_widths, [0; 22]);
    assert_eq!(
        parser.parse(&p, &data, &[[0; 22]; 2]),
        reference.parse(&p, &data, &[[0; 22]; 2])
    );
    let mut bad = p.clone();
    bad.effective_bands = 1;
    assert!(matches!(
        parser.parse(&bad, &data, &[[0; 22]; 2]),
        Err(FullBandError::Invalid(_))
    ));
    assert_eq!(
        parser.parse(&p, &data, &[[0; 22]; 2]),
        Err(FullBandError::NeedRandomAccess)
    );
    p.is_sync = true;
    let mut w = Writer::default();
    w.uniform(21, 22);
    let a = parser.parse(&p, &w.bytes(20), &[[0; 22]; 2]).unwrap();
    assert_eq!(a.coded_bands, 0);
    assert_eq!(a.model, None);
    assert_eq!(a.first_widths[..21], [1; 21]);
    assert_eq!(a.unallocated_bits, 160 - w.0.len() as u32 - 21);
    parser.reset();
    p.is_sync = false;
    assert_eq!(
        parser.parse(&p, &data, &[[0; 22]; 2]),
        Err(FullBandError::NeedRandomAccess)
    );
}

#[test]
fn foundation_reference_matches_sdk_and_becomes_model_four_history() {
    // Synthetic foundation allocation vector:
    // 17 bands, model 5, quant=1, basic foundation, parameter=10, k=0, zero deltas.
    let mut p = prefix(1);
    p.effective_bands = 17;
    let mut data = [0; 512];
    data[..5].copy_from_slice(&[0x0e, 0xfe, 0x3f, 0xff, 0xe0]);
    let mut parser = AllocationParser::new();
    let a = parser.parse(&p, &data, &[[0; 22]; 2]).unwrap();
    assert_eq!(a.model, Some(5));
    assert_eq!(a.model_parameter, 10);
    assert_eq!(a.end_bit, 35);
    assert_eq!(a.unallocated_bits, 2278);
    assert_eq!(
        a.raw_allocation,
        [
            63, 61, 59, 57, 55, 53, 51, 49, 97, 93, 89, 171, 165, 157, 149, 213, 201, 0, 0, 0, 0, 0
        ]
    );
    assert_eq!(
        a.first_widths,
        [
            7, 7, 6, 6, 6, 6, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 4, 0, 0, 0, 0, 0
        ]
    );
    let mut independent = AllocationParser::new();
    let b = independent
        .parse(&p, &simple(&p, 5).bytes(512), &[[0; 22]; 2])
        .unwrap();
    p.is_sync = false;
    let prediction = simple(&p, 4).bytes(512);
    assert_eq!(
        parser
            .parse(&p, &prediction, &[[0; 22]; 2])
            .unwrap()
            .raw_allocation,
        a.raw_allocation
    );
    parser.reset();
    assert_eq!(
        independent
            .parse(&p, &prediction, &[[0; 22]; 2])
            .unwrap()
            .raw_allocation,
        b.raw_allocation
    );
}

#[test]
fn foundation_rejects_degenerate_golomb_alphabet_and_over_budget() {
    let p = prefix(1);
    let mut w = Writer::default();
    w.uniform(20, 22); // Only the first band is coded.
    w.uniform(5, 6);
    w.unary(6, 7);
    w.uint(0, 1);
    assert_eq!(
        AllocationParser::new().parse(&p, &w.bytes(100), &[[0; 22]; 2]),
        Err(FullBandError::Invalid("foundation Golomb alphabet"))
    );
    let mut w = Writer::default();
    w.uniform(20, 22);
    w.uniform(5, 6);
    w.unary(0, 7);
    w.uint(0, 1);
    w.uniform(6, 7); // Endpoint selects direct uniform coding, k=7.
    w.uniform(67, 68); // Maximum first-band allocation: 68 bits plus other bands.
    let mut parser = AllocationParser::new();
    let a = parser.parse(&p, &w.bytes(100), &[[0; 22]; 2]).unwrap();
    assert_eq!(a.raw_allocation[0], 68);
    assert_eq!(a.first_widths[0], 7);
    assert_eq!(a.spectral_bits[0], 61);
    assert_eq!(
        parser.parse(&p, &w.bytes(8), &[[0; 22]; 2]),
        Err(FullBandError::Invalid("allocation exceeds payload"))
    );
    let mut predicted = p.clone();
    predicted.is_sync = false;
    assert_eq!(
        parser.parse(&predicted, &simple(&predicted, 5).bytes(100), &[[0; 22]; 2]),
        Err(FullBandError::NeedRandomAccess)
    );
}

#[test]
fn foundation_truncation_keeps_committed_history_for_retry() {
    let mut p = prefix(2);
    let data = simple(&p, 5).bytes(100);
    let mut parser = AllocationParser::new();
    parser.parse(&p, &data, &[[0; 22]; 2]).unwrap();
    let mut reference = parser.clone();
    assert!(matches!(
        parser.parse(&p, &data[..2], &[[0; 22]; 2]),
        Err(FullBandError::NeedMoreData { .. })
    ));
    p.is_sync = false;
    let next = simple(&p, 4).bytes(100);
    assert_eq!(
        parser.parse(&p, &next, &[[0; 22]; 2]),
        reference.parse(&p, &next, &[[0; 22]; 2])
    );
}

#[test]
fn malformed_payloads_and_public_parameters_are_bounded() {
    let p = prefix(1);
    let mut state = 0x8230_8712_u32;
    for _ in 0..5000 {
        let mut data = [0; 128];
        for byte in &mut data {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            *byte = (state >> 24) as u8;
        }
        let size = state as usize % 129;
        let a = AllocationParser::new().parse(&p, &data[..size], &[[0; 22]; 2]);
        let b = AllocationParser::new().parse(&p, &data[..size], &[[0; 22]; 2]);
        assert_eq!(a, b);
        if let Ok(frame) = a {
            assert!(frame.end_bit <= size * 8);
            assert!(frame.first_widths.iter().all(|&v| v <= 8));
        }
    }
    let data = simple(&p, 0).bytes(100);
    assert!(
        AllocationParser::new()
            .parse(&p, &data, &[[i32::MAX; 22]; 2])
            .is_err()
    );
    for (channels, bands, first, count) in [
        (0, 21, 0, 1),
        (2, 255, 0, 2),
        (2, 21, 255, 1),
        (1, 21, 0, 2),
    ] {
        let mut bad = p.clone();
        bad.channels = channels;
        bad.effective_bands = bands;
        bad.first_effective_channel = first;
        bad.effective_channels = count;
        assert!(
            AllocationParser::new()
                .parse(&bad, &data, &[[0; 22]; 2])
                .is_err()
        );
    }
}
