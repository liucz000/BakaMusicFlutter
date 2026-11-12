use super::*;

fn normalized(coding: CodingMode, channels: u8, bands: u8) -> NormalizedSpectrum {
    NormalizedSpectrum {
        vectors: [[0.25; 1024]; 2],
        channels,
        bands,
        coding,
        noise_seed: 123456,
        hole_fill_counts: Default::default(),
    }
}

#[test]
fn final_mean_and_q10_fraction_are_applied_without_changing_input() {
    let input = normalized(CodingMode::Full, 2, 22);
    let before = input.clone();
    let mut energies = [[0; 22]; 2];
    for band in 0..22 {
        energies[0][band] = 1024 - MEAN_Q10[band];
        energies[1][band] = 512 - MEAN_Q10[band];
    }
    let output = input.apply_final_energy(&energies).unwrap();
    assert_eq!(output.gains[0], [2.; 22]);
    assert_eq!(output.gains[1], [std::f32::consts::SQRT_2; 22]);
    assert_eq!(output.vectors[0], [0.5; 1024]);
    assert_eq!(output.vectors[1], [0.25 * std::f32::consts::SQRT_2; 1024]);
    assert_eq!(output.noise_seed, input.noise_seed);
    assert_eq!(input, before);
}

#[test]
fn silence_sentinel_and_threshold_clear_instead_of_multiplying() {
    let mut input = normalized(CodingMode::Full, 1, 22);
    let mut energy = [[-32768; 22]; 2];
    energy[0][0] = -32768 - MEAN_Q10[0];
    energy[0][1] = -32769 - MEAN_Q10[1];
    energy[0][2] = -32767 - MEAN_Q10[2];
    input.vectors[0][0] = f32::NAN; // A zeroed band never propagates stale data.
    let output = input.apply_final_energy(&energy).unwrap();
    assert_eq!(&output.vectors[0][..16], &[0.; 16]);
    assert!(output.gains[0][2] > 0.);
    assert_eq!(&output.vectors[0][24..], &[0.; 1000]);
    assert_eq!(output.vectors[1], [0.; 1024]);
    input.coding = CodingMode::Silent;
    let silent = input.apply_final_energy(&[[i32::MAX; 22]; 2]).unwrap();
    assert_eq!(silent.vectors, [[0.; 1024]; 2]);
    assert_eq!(silent.gains, [[0.; 22]; 2]);
}

#[test]
fn bandwidth_and_single_sided_modes_clear_all_unused_coefficients() {
    for bands in [17, 19, 21, 22] {
        for (coding, active) in [(CodingMode::LeftOnly, 0), (CodingMode::RightOnly, 1)] {
            let input = normalized(coding, 2, bands);
            let end: usize = BAND_SIZES[..bands as usize]
                .iter()
                .map(|&n| n as usize)
                .sum();
            let output = input.apply_final_energy(&[[0; 22]; 2]).unwrap();
            assert!(output.vectors[active][..end].iter().all(|&v| v > 0.));
            assert!(output.vectors[active][end..].iter().all(|&v| v == 0.));
            assert!(
                output.gains[active][bands as usize..]
                    .iter()
                    .all(|&v| v == 0.)
            );
            assert_eq!(output.vectors[1 - active], [0.; 1024]);
            assert_eq!(output.gains[1 - active], [0.; 22]);
        }
    }
}

#[test]
fn invalid_energy_and_nonfinite_products_fail_without_mutation() {
    let input = normalized(CodingMode::Full, 2, 22);
    let original = input.clone();
    for bad in [i32::MAX, 200 * 1024] {
        let mut energy = [[0; 22]; 2];
        energy[1][21] = bad;
        assert!(input.apply_final_energy(&energy).is_err());
        assert_eq!(input, original);
        assert_eq!(energy[1][21], bad);
    }
    for bad in [f32::NAN, f32::INFINITY, f32::MAX] {
        let mut input = input.clone();
        input.vectors[1][1023] = bad;
        assert!(input.apply_final_energy(&[[0; 22]; 2]).is_err());
        assert_eq!(input.vectors[1][1023].to_bits(), bad.to_bits());
    }
}
