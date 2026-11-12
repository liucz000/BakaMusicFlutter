use super::*;

#[test]
fn beta_norms_cover_endpoints_symmetry_and_invalid_values() {
    assert_eq!(split_norms(-32767).unwrap(), [0.0, 1.0]);
    assert_eq!(split_norms(32767).unwrap(), [1.0, 0.0]);
    assert_eq!(
        split_norms(0).unwrap(),
        [std::f32::consts::FRAC_1_SQRT_2; 2]
    );
    for beta in -32766..=32766 {
        let [a, b] = split_norms(beta).unwrap();
        let [opposite_b, opposite_a] = split_norms(-beta).unwrap();
        assert!(a.is_finite() && b.is_finite() && a > 0.0 && b > 0.0);
        assert!((a * a + b * b - 1.0).abs() <= 3.0e-7);
        assert!((a - opposite_a).abs() <= 2.0e-7);
        assert!((b - opposite_b).abs() <= 2.0e-7);
    }
    for beta in [i32::MIN, -32768, 32768, i32::MAX] {
        assert!(split_norms(beta).is_err());
    }
}

#[test]
fn signed_pulse_gain_and_disabled_smoothing() {
    let mut vector = [0.0; 2];
    reconstruct(&[-3, 4], 1.0, 1, 7, 0, &mut vector);
    assert_eq!(vector, [-0.6, 0.8]);
    reconstruct(&[-3, 4], 0.25, 1, 7, 3, &mut vector);
    assert_eq!(vector, [-0.15, 0.2]);
    let mut sparse = [0.0; 8];
    reconstruct(&[0, 0, -2, 0, 0, 0, 0, 0], 0.5, 1, 2, 0, &mut sparse);
    assert_eq!(sparse, [0.0, 0.0, -0.5, 0.0, 0.0, 0.0, 0.0, 0.0]);
}

#[test]
fn smoothing_rounding_preserves_the_later_hole_fill_direction() {
    // Synthetic basis vector, N=24/K=7/level=2. Platform powf rounding
    // can differ by one ULP for (7/24)^0.73, which can flip SHF's
    // dominant M/S decision. A loose energy-only assertion misses it.
    let mut vector = [0.0; 24];
    vector[0] = 1.0;
    recondition(&mut vector, 1, 7, 2);
    let mut expected = [0_u32; 24];
    expected[0] = 1_065_183_358;
    expected[6] = 1_030_593_947;
    expected[12] = 3_178_077_595;
    expected[18] = 1_038_955_882;
    assert_eq!(vector.map(f32::to_bits), expected);
}

#[test]
fn smoothing_preserves_energy_across_blocks_and_remainders() {
    for n in 2..=208 {
        for blocks in [1, 2, 4, 8, 16]
            .into_iter()
            .filter(|&b| usize::from(b) <= n)
        {
            for k in [1, 2, 7, 32, 128, 256] {
                for level in 0..=3 {
                    let mut pulses = [0_i16; 208];
                    pulses[0] = -(k as i16 / 2);
                    pulses[n - 1] = k as i16 + pulses[0];
                    let mut output = [0.0_f32; 208];
                    reconstruct(&pulses[..n], 0.25, blocks, k, level, &mut output[..n]);
                    assert!(output.iter().all(|v| v.is_finite()));
                    let energy: f32 = output.iter().map(|v| v * v).sum();
                    assert!(
                        (energy - 0.0625).abs() <= 1.0e-7,
                        "N={n} blocks={blocks} K={k} level={level}: energy={energy}"
                    );
                    assert!(output[n..].iter().all(|v| *v == 0.0));
                }
            }
        }
    }
}
