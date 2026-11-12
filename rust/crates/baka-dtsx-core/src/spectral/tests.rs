use super::*;
use crate::LongTermParameters;

fn prefix(channels: u8) -> FullBandPrefix {
    FullBandPrefix {
        is_sync: true,
        coding_mode: CodingMode::Full,
        channels,
        effective_bands: 17,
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

fn allocation(channels: u8, budget: u32) -> AllocationFrame {
    AllocationFrame {
        model: None,
        model_parameter: 0,
        coded_bands: 0,
        ms_mono_bands: 0,
        stereo: [if channels == 1 { 0 } else { 2 }; 22],
        lr_regions: [0; 3],
        first_widths: [0; 22],
        spectral_bits: [0; 22],
        raw_allocation: [0; 22],
        unallocated_bits: budget,
        end_bit: 0,
    }
}

#[test]
fn late_priority_saturation_and_stereo_remainder() {
    let p = prefix(2);
    let a = allocation(2, 16);
    let mut spectrum = SpectralFrame::read(&p, &[0; 2], 0, &a, &[[0; 22]; 2]).unwrap();
    spectrum.end_bit = 3;
    spectrum.late_reserved[..4].copy_from_slice(&[1, 0, 1, 1]);
    let mut first = [8; 22];
    first[..4].copy_from_slice(&[1, 7, 8, 6]);
    let widths = spectrum.late_widths(&p, 2, &first).unwrap();
    assert_eq!(&widths[..4], &[3, 1, 0, 2]);
    assert!(widths[4..].iter().all(|&v| v == 0));
    let late = spectrum.read_late_refinement(&p, &[0; 2], &first).unwrap();
    assert_eq!(late.end_bit, 15);
    assert_eq!(spectrum.late_widths(&p, 2, &[8; 22]).unwrap(), [0; 22]);
    spectrum.end_bit = 15;
    assert!(spectrum.late_widths(&p, 2, &first).is_err());
    spectrum.late_reserved.fill(0);
    assert_eq!(spectrum.late_widths(&p, 2, &first).unwrap(), [0; 22]);
    assert!(spectrum.late_widths(&p, 2, &[9; 22]).is_err());
}

#[test]
fn zero_coded_bands_and_silent_frames_do_not_consume_spectrum() {
    for channels in 1..=2 {
        let mut p = prefix(channels);
        let a = allocation(channels, 240);
        let result = SpectralFrame::read(&p, &[0; 30], 0, &a, &[[0; 22]; 2]).unwrap();
        assert_eq!(result.end_bit, 0);
        assert_eq!(result.pulses, [[0; 1024]; 2]);
        let last = result
            .read_late_refinement(&p, &[0; 30], &a.first_widths)
            .unwrap();
        assert_eq!(last.end_bit, (17 * 8 * usize::from(channels)).min(240));
        p.coding_mode = CodingMode::Silent;
        let result =
            SpectralFrame::read(&p, &[], 0, &allocation(channels, 0), &[[0; 22]; 2]).unwrap();
        assert_eq!(
            result
                .read_late_refinement(&p, &[], &[0; 22])
                .unwrap()
                .end_bit,
            0
        );
    }
}

#[test]
fn normalized_holes_preserve_frame_seed_isolation_and_unused_planes() {
    for bands in [17, 19, 21, 22] {
        let mut p = prefix(1);
        p.effective_bands = bands;
        let a = allocation(1, 0);
        let (_, disabled) = NormalizedSpectrum::read(&p, &[], 0, &a, &[[0; 22]; 2], 123).unwrap();
        assert_eq!(disabled.noise_seed, 123);
        assert_eq!(disabled.vectors, [[0.; 1024]; 2]);
        assert_eq!(disabled.hole_fill_counts, HoleFillCounts::default());
        p.spectral_hole_fill = true;
        let (integers, filled) =
            NormalizedSpectrum::read(&p, &[], 0, &a, &[[0; 22]; 2], 123).unwrap();
        assert_eq!(integers.end_bit, 0);
        assert_eq!(integers.pulses, [[0; 1024]; 2]);
        assert_eq!(filled.bands().count(), usize::from(bands));
        let used: usize = filled.bands().map(|v| v[0].len()).sum();
        assert!(filled.vectors[0][used..].iter().all(|&v| v == 0.0));
        assert_eq!(filled.vectors[1], [0.; 1024]);
        assert_eq!(filled.hole_fill_counts.noise_partitions, 1);
        assert_eq!(
            filled.hole_fill_counts.copied_partitions,
            u32::from(bands) - 1
        );
        for [left, _] in filled.bands() {
            assert!((hole_fill::energy(left) - 1.0).abs() < 2e-6);
        }
        let mut expected_seed = 123;
        for _ in 0..8 {
            crate::noise_sequence::waveform_noise(&mut expected_seed);
        }
        assert_eq!(filled.noise_seed, expected_seed);
        let (_, other) = NormalizedSpectrum::read(&p, &[], 0, &a, &[[0; 22]; 2], 456).unwrap();
        assert_ne!(filled.vectors, other.vectors);
        let repeated = NormalizedSpectrum::read(&p, &[], 0, &a, &[[0; 22]; 2], 123).unwrap();
        assert_eq!(repeated, (integers, filled));
        p.coding_mode = CodingMode::Silent;
        let (_, silent) = NormalizedSpectrum::read(&p, &[], 0, &a, &[[0; 22]; 2], 456).unwrap();
        assert_eq!(silent.noise_seed, 456);
        assert_eq!(silent.vectors, [[0.; 1024]; 2]);
        assert_eq!(silent.hole_fill_counts, HoleFillCounts::default());
    }
}

#[test]
fn balanced_lr_rounding_regions_and_single_sides() {
    let p = prefix(2);
    let mut a = allocation(2, 0);
    let mut fine = [[0; 22]; 2];
    fine[1][0] = 1;
    assert_eq!(lr_allocation(p.coding_mode, &a, &fine, 0, 7), [3, 4]);
    a.lr_regions = [1, 2, 3];
    assert_eq!(lr_allocation(p.coding_mode, &a, &fine, 3, 21), [12, 9]);
    assert_eq!(lr_allocation(p.coding_mode, &a, &fine, 4, 21), [9, 12]);
    assert_eq!(lr_allocation(p.coding_mode, &a, &fine, 12, 21), [16, 5]);
    assert_eq!(
        lr_allocation(CodingMode::RightOnly, &a, &fine, 12, 21),
        [0, 21]
    );
    assert_eq!(running_balance(-15, 5), -3);
    assert_eq!(running_balance(-15, 4), -3);
    assert_eq!(surplus(10, 2, 32767, 0), 0);
    assert_eq!(surplus(10, 2, -32767, 0), 5);
}

#[test]
fn bounds_and_deterministic_payloads_are_panic_free() {
    let mut seed = 0x7687_aafe_u32;
    let mut random = || {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        seed
    };
    for case in 0..2000 {
        let mut p = prefix(1 + (case % 2) as u8);
        p.high_resolution = case % 3 == 0;
        p.short_mdct = case % 5 == 0;
        p.reconditioning = (case % 4) as u8;
        p.spectral_hole_fill = case % 7 < 4;
        let mut a = allocation(p.channels, 0);
        a.coded_bands = 17;
        a.model = Some(0);
        for band in 0..17 {
            a.spectral_bits[band] = (random() % 150) as u16;
            if p.channels == 2 {
                a.stereo[band] = 1 + (random() % 3) as u8;
            }
            p.tf_changes[band] =
                (random() % if band < 8 { 4 } else { 5 }) as i8 - if p.short_mdct { 3 } else { 0 };
        }
        let total: usize = a.spectral_bits[..17].iter().map(|&v| usize::from(v)).sum();
        let bytes = total.div_ceil(8);
        a.unallocated_bits = (bytes * 8 - total) as u32;
        let data: Vec<u8> = (0..bytes).map(|_| random() as u8).collect();
        let mut events = 0;
        let result =
            SpectralFrame::read_with_observer(&p, &data, 0, &a, &[[0; 22]; 2], |_| events += 1)
                .unwrap();
        assert!(events < 4096);
        assert!(result.end_bit <= bytes * 8);
        let (rebuilt_integers, reconstruction) =
            PulseReconstruction::read(&p, &data, 0, &a, &[[0; 22]; 2]).unwrap();
        assert_eq!(rebuilt_integers, result);
        assert!(
            reconstruction
                .vectors
                .iter()
                .flatten()
                .all(|v| v.is_finite() && v.abs() <= 1.000001)
        );
        let (normalized_integers, normalized) =
            NormalizedSpectrum::read(&p, &data, 0, &a, &[[0; 22]; 2], case ^ 0xa123_b456).unwrap();
        assert_eq!(normalized_integers, result);
        for vectors in normalized.bands() {
            for plane in vectors {
                assert!(plane.iter().all(|v| v.is_finite()));
                assert!(hole_fill::energy(plane) <= 1.00001);
            }
        }
        let late = result
            .read_late_refinement(&p, &data, &a.first_widths)
            .unwrap();
        assert!(late.end_bit <= bytes * 8);
        if bytes != 0 {
            assert!(SpectralFrame::read(&p, &data[..bytes - 1], 0, &a, &[[0; 22]; 2]).is_err());
            assert!(
                NormalizedSpectrum::read(&p, &data[..bytes - 1], 0, &a, &[[0; 22]; 2], 0).is_err()
            );
        }
        let mut bad = a.clone();
        bad.unallocated_bits = u32::MAX;
        assert!(SpectralFrame::read(&p, &data, 0, &bad, &[[0; 22]; 2]).is_err());
        p.tf_changes[0] = i8::MAX;
        assert!(SpectralFrame::read(&p, &data, 0, &a, &[[0; 22]; 2]).is_err());
        assert!(NormalizedSpectrum::read(&p, &data, 0, &a, &[[0; 22]; 2], 0).is_err());
        assert!(SpectralFrame::read(&p, &data, usize::MAX, &a, &[[0; 22]; 2]).is_err());
        p.tf_changes[0] = 0;
        p.reconditioning = 4;
        assert!(PulseReconstruction::read(&p, &data, 0, &a, &[[0; 22]; 2]).is_err());
    }
}
