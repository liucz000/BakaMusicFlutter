use super::*;

pub(crate) fn profile() -> GeqProfile {
    let mut c = *GeqControls::default().words();
    c[1] = 1;
    c[13] = 1;
    c[3] = 0x20000000;
    GeqProfile::new(
        std::array::from_fn(|i| 0.8 - i as f32 * 0.15),
        [1.; 10],
        GeqControls::from_words(c).unwrap(),
    )
    .unwrap()
}

#[test]
fn validation_is_atomic_and_bounded() {
    for i in 0..CONTROL_WORDS {
        let mut c = *GeqControls::default().words();
        c[i] = u32::MAX;
        assert_eq!(GeqControls::from_words(c), Err(Error::Profile));
    }
    for gain in [MIN_BAND_Q28, MAX_BAND_Q28] {
        let mut c = *GeqControls::default().words();
        c[3] = gain as u32;
        assert!(GeqControls::from_words(c).is_ok());
    }
    for a in [-1., 1., f32::NAN, f32::INFINITY] {
        assert!(GeqProfile::new([a; 10], [1.; 10], GeqControls::default()).is_err());
    }
    for m in [-16.1, 16.1, f32::NAN, f32::INFINITY] {
        assert!(GeqProfile::new([0.; 10], [m; 10], GeqControls::default()).is_err());
    }
    let mut p = GeqProcessor::new(profile());
    let initial = p.history;
    assert_eq!(p.process_in_place(&mut [1.; 126]), Err(Error::Buffer));
    let mut x = [1.; 128];
    x[127] = f32::NAN;
    assert_eq!(p.process_in_place(&mut x), Err(Error::Samples));
    assert_eq!(x[0], 1.);
    assert_eq!(p.history, initial);
    let mut bytes = b"BHPXGE01".to_vec();
    bytes.extend(48000u32.to_le_bytes());
    for v in [0.5f32; 20] {
        bytes.extend(v.to_le_bytes());
    }
    for v in GeqControls::default().words() {
        bytes.extend(v.to_le_bytes());
    }
    assert!(GeqProfile::from_bytes(&bytes).is_ok());
    for n in 0..bytes.len() {
        assert!(GeqProfile::from_bytes(&bytes[..n]).is_err());
    }
    bytes.push(0);
    assert!(GeqProfile::from_bytes(&bytes).is_err());
}

#[test]
fn rate_identity_profile_bytes_and_checkpoint_lifecycle() {
    assert_eq!(profile().sample_rate(), 48000);
    for rate in [44100_u32, 48000] {
        let old = profile();
        let mut bytes = b"BHPXGE01".to_vec();
        bytes.extend(rate.to_le_bytes());
        for value in old.warp.into_iter().chain(old.modifiers) {
            bytes.extend(value.to_le_bytes());
        }
        for word in old.controls.words() {
            bytes.extend(word.to_le_bytes());
        }
        let model = GeqProfile::from_bytes(&bytes).unwrap();
        assert_eq!(model.sample_rate(), rate);
        let mut p = GeqProcessor::new(model);
        let mut x = [0.25; 128];
        p.process_in_place(&mut x).unwrap();
        let mut other = p.clone();
        let mut a = [0.; 128];
        let mut b = a;
        p.process_in_place(&mut a).unwrap();
        other.process_in_place(&mut b).unwrap();
        assert_eq!(a, b);
        assert_eq!(p.history, other.history);
        assert_eq!(other.sample_rate(), rate);
        p.reset();
        assert_eq!(p.sample_rate(), rate);
        assert_eq!(p.controls(), other.controls());
        assert_eq!(p.history, [[[0.; 6]; BANDS]; 2]);
    }
    for rate in [0, 32000, 88200, 96000, u32::MAX] {
        assert!(
            GeqProfile::with_sample_rate([0.; BANDS], [1.; BANDS], GeqControls::default(), rate)
                .is_err()
        );
    }
}

#[test]
fn bypass_disable_reenable_clone_reset_and_neutral_phase() {
    let mut p = GeqProcessor::new(profile());
    let mut x = [0.; 128];
    x[0] = 1.;
    x[1] = 0.5;
    p.process_in_place(&mut x).unwrap();
    let saved = p.clone();
    let mut c = *p.controls().words();
    c[0] = 1;
    p.set_controls(GeqControls::from_words(c).unwrap());
    let mut dry = [0.1; 128];
    p.process_in_place(&mut dry).unwrap();
    assert_eq!(dry, [0.1; 128]);
    assert_eq!(p.history, saved.history);
    c[0] = 0;
    c[1] = 0;
    p.set_controls(GeqControls::from_words(c).unwrap());
    p.process_in_place(&mut dry).unwrap();
    assert_eq!(p.history[0], saved.history[0]);
    assert_ne!(p.history[1], saved.history[1]);
    c[1] = 1;
    p.set_controls(GeqControls::from_words(c).unwrap());
    let mut clone = p.clone();
    let mut a = [0.; 128];
    let mut b = a;
    p.process_in_place(&mut a).unwrap();
    clone.process_in_place(&mut b).unwrap();
    assert_eq!(a, b);
    assert_eq!(p.history, clone.history);
    p.reset();
    assert_eq!(p.history, [[[0.; 6]; 10]; 2]);
    assert_eq!(p.controls(), clone.controls());
    // Enabled unity-gain GEQ is a phase network, not a transparent shortcut.
    c[3] = 0x10000000;
    let mut neutral = GeqProcessor::new(
        GeqProfile::new([0.; 10], [1.; 10], GeqControls::from_words(c).unwrap()).unwrap(),
    );
    let mut impulse = [0.; 128];
    impulse[0] = 1.;
    neutral.process_in_place(&mut impulse).unwrap();
    assert_ne!(impulse[0], 1.);
}

#[test]
fn cleanup_uses_double_threshold_and_preserves_feedforward() {
    let mut p = GeqProcessor::new(profile());
    p.history[0][0] = [1e-20; 6];
    let mut input = [1e-20; 128];
    p.process_in_place(&mut input).unwrap();
    for h in p.history.iter().flatten() {
        for i in [1, 2, 4, 5] {
            assert_eq!(h[i], 0.);
        }
    }
    assert_ne!(p.history[0][0][0], 0.);
}

#[test]
#[ignore = "requires local licensed SDK trace"]
fn original_sdk_geq_history() {
    let base = std::env::var("BAKA_HPX_GEQ_TRACE").unwrap();
    let bytes = std::fs::read(format!("{base}.geq-profile")).unwrap();
    let mut p = GeqProcessor::new(GeqProfile::from_bytes(&bytes).unwrap());
    let read = |name| -> Vec<u32> {
        let data = std::fs::read(format!("{base}.geq-{name}")).unwrap();
        assert!(data.len().is_multiple_of(4));
        data.as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect()
    };
    let input = read("input");
    let output = read("output");
    let state = read("history");
    let controls = read("controls");
    assert!(!input.is_empty() && input.len().is_multiple_of(128));
    let blocks = input.len() / 128;
    assert_eq!(output.len(), input.len());
    assert_eq!(state.len(), blocks * 140);
    assert_eq!(controls.len(), blocks * CONTROL_WORDS);
    for i in 0..blocks {
        p.set_controls(
            GeqControls::from_words(controls[i * 25..i * 25 + 25].try_into().unwrap()).unwrap(),
        );
        let mut x: Vec<_> = input[i * 128..i * 128 + 128]
            .iter()
            .map(|&x| f32::from_bits(x))
            .collect();
        p.process_validated(&mut x);
        assert_eq!(
            x.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
            output[i * 128..i * 128 + 128],
            "PCM block {i}"
        );
        let actual: Vec<_> = p
            .gains
            .iter()
            .flatten()
            .chain(p.history.iter().flatten().flatten())
            .map(|v| v.to_bits())
            .collect();
        assert_eq!(actual, state[i * 140..i * 140 + 140], "history block {i}");
    }
}
