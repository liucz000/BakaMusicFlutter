use super::*;

fn band(index: usize, stereo: u8) -> Band {
    Band {
        index,
        offset: BAND_SIZES[..index].iter().map(|&v| v as usize).sum(),
        length: BAND_SIZES[index] as usize,
        stereo,
        base_blocks: 1,
        change: 0,
        reconditioning: 0,
        requested: 0,
        last: false,
    }
}

#[test]
fn hole_modes_keep_seed_and_gain_contracts() {
    let mut vector = [9.0; 8];
    let mut counts = HoleFillCounts::default();
    let mut seed = 123;
    fill(&mut vector, None, 0.25, false, &mut seed, &mut counts).unwrap();
    assert_eq!(vector, [0.; 8]);
    assert_eq!(seed, 123);
    let mut source = [0.0; 8];
    source[3] = -2.;
    fill(
        &mut vector,
        Some(&source),
        0.25,
        true,
        &mut seed,
        &mut counts,
    )
    .unwrap();
    assert_eq!(vector[3], -0.25);
    assert_eq!(seed, 123);
    fill(&mut vector, None, 0.25, true, &mut seed, &mut counts).unwrap();
    assert!((energy(&vector) - 0.0625).abs() < 2e-8);
    let noise_seed = seed;
    let noise = vector;
    seed = 123;
    fill(
        &mut vector,
        Some(&[0.; 8]),
        0.25,
        true,
        &mut seed,
        &mut counts,
    )
    .unwrap();
    assert_eq!(vector, noise);
    assert_eq!(seed, noise_seed);
    assert_eq!(
        counts,
        HoleFillCounts {
            copied_partitions: 1,
            noise_partitions: 2,
            disabled_partitions: 1
        }
    );
}

#[test]
fn source_boundary_retention_mask_and_aggressive_smoothing_gate() {
    let mut holes = HoleFill::default();
    let lognorms = [[0; 22]; 2];
    holes.prepare(band(0, 0), &lognorms).unwrap();
    assert!(!holes.available);
    holes.history[2][..8].fill(1.);
    holes.prepare(band(1, 0), &lognorms).unwrap();
    assert!(holes.available);
    assert_eq!(&holes.sources[0][..8], &[1.; 8]);
    holes.prepare(band(2, 0), &lognorms).unwrap();
    assert_eq!(holes.boundary_band, 1);
    assert_eq!(&holes.sources[0][..8], &[1.; 8]);
    let mut current = band(2, 0);
    current.reconditioning = 3;
    holes.prepare(current, &lognorms).unwrap();
    assert!(!holes.available);
    current.change = 1;
    holes.prepare(current, &lognorms).unwrap();
    assert!(holes.available);
    holes.history[2][48] = 1.;
    current = band(8, 0);
    current.base_blocks = 8;
    current.requested = 3;
    holes.prepare(current, &lognorms).unwrap();
    assert_eq!(holes.boundary_band, 8);
    assert!(holes.masked);
    assert_eq!(
        holes.empty_blocks,
        [false, true, true, true, true, true, true, true]
    );
    assert_eq!(holes.sources[0][0], 1.);
    assert!(holes.sources[0][1..16].iter().all(|&v| v == 0.));
}

#[test]
fn stereo_to_mono_uses_energy_weighted_dominant_component() {
    let mut holes = HoleFill::default();
    let mut vectors = [[0.; 1024]; 2];
    vectors[0][0] = 1.;
    vectors[1][0] = -1.;
    let mut lognorms = [[0; 22]; 2];
    holes.prepare(band(0, 2), &lognorms).unwrap();
    holes.store(band(0, 2), &vectors, &lognorms).unwrap();
    assert_eq!(&holes.history[2][..8], &[0.; 8]);
    lognorms[0][0] = 1024;
    holes.prepare(band(1, 1), &lognorms).unwrap();
    assert!((holes.history[2][0] - 8.0_f32.sqrt()).abs() < 5e-7);
    assert_eq!(&holes.history[2][..8], &holes.history[3][..8]);
    assert_eq!(&holes.sources[0][..8], &holes.sources[1][..8]);
    lognorms[0][0] = i32::MAX;
    assert!(holes.store(band(0, 1), &vectors, &lognorms).is_err());
}

#[test]
fn restored_mean_preserves_the_dominant_component_at_a_rounding_tie() {
    // Synthetic orthogonal unit vectors. Without restoring band 5's mean,
    // rounded M/S energies tie; with the mean, S is one f32 step larger.
    let mut vectors = [[0.; 1024]; 2];
    vectors[0][40..42].copy_from_slice(&[5.0 / 13.0, 12.0 / 13.0]);
    vectors[1][40..42].copy_from_slice(&[-12.0 / 13.0, 5.0 / 13.0]);
    let mut lognorms = [[0; 22]; 2];
    lognorms[0][5] = 2;
    lognorms[1][5] = -508;
    let mut stored = HoleFill::default();
    stored.store(band(5, 1), &vectors, &lognorms).unwrap();
    // The mid component would be negative at the first coordinate.
    assert!(stored.history[2][40] > 0.0);
    assert_eq!(&stored.history[2][40..48], &stored.history[3][40..48]);
    assert!((energy(&stored.history[2][40..48]) - 8.0).abs() < 2e-6);

    let mut transition = HoleFill::default();
    transition.prepare(band(5, 3), &lognorms).unwrap();
    transition.store(band(5, 3), &vectors, &lognorms).unwrap();
    transition.prepare(band(6, 1), &lognorms).unwrap();
    assert_eq!(&transition.history[2][40..48], &stored.history[2][40..48]);
}

#[test]
fn mean_restoration_keeps_the_absent_energy_sentinel() {
    let mut vectors = [[0.; 1024]; 2];
    vectors[0][0] = 1.;
    vectors[1][1] = 1.;
    let mut lognorms = [[0; 22]; 2];
    lognorms[0][0] = -32768;
    lognorms[1][0] = -32768 - MEAN_Q10[0];
    let mut holes = HoleFill::default();
    holes.store(band(0, 1), &vectors, &lognorms).unwrap();
    // Both adjusted weights are 2^-32, so the selected M vector is balanced.
    assert!((holes.history[2][0] - 2.0).abs() < 5e-7);
    assert!((holes.history[2][1] - 2.0).abs() < 5e-7);
}
