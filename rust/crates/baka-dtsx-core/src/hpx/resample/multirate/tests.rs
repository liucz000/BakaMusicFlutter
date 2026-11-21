use super::*;

#[test]
fn computed_compensation_respects_unity_saturation_target_and_delay() {
    assert_eq!(
        HighBandControls::from_low_band(0, 0, None)
            .unwrap()
            .gain_q31(),
        0x7fffac00
    );
    assert_eq!(
        HighBandControls::from_low_band(1 << 28, 2304, None)
            .unwrap()
            .gain_q31(),
        1 << 29
    );
    let c = HighBandControls::from_low_band(1 << 28, 2304, Some(-20)).unwrap();
    assert_eq!(c.delay_frames(), 2304);
    assert_eq!(
        c.gain_q31(),
        (((0.1_f32 * 1073741824.) as u64 * (1 << 29)) >> 30) as u32
    );
    assert!(HighBandControls::from_low_band(u32::MAX, 0, None).is_err());
    assert!(HighBandControls::from_low_band(0, 2365, None).is_err());
    for db in [-41, 1] {
        assert!(HighBandControls::from_low_band(0, 0, Some(db)).is_err());
    }
}

#[test]
fn private_sdk_computed_compensation() {
    let Ok(path) = std::env::var("BAKA_HPX_GAIN_DELAY_TRACE") else {
        return;
    };
    let bytes = std::fs::read(path).unwrap();
    assert_eq!(bytes.len(), 5904 * 28);
    for row in bytes.as_chunks::<28>().0.iter() {
        let w: [u32; 7] =
            std::array::from_fn(|i| u32::from_le_bytes(row[i * 4..i * 4 + 4].try_into().unwrap()));
        let c = HighBandControls::from_low_band(
            w[0],
            w[1] as usize,
            (w[2] == 0 && w[3] == 1).then_some(w[4] as i32),
        )
        .unwrap();
        assert_eq!(c.delay_frames(), w[5] as usize, "input {:?}", &w[..5]);
        assert_eq!(c.gain_q31(), w[6], "input {:?}", &w[..5]);
    }
}

fn profile(order: usize) -> MultiRateProfile {
    MultiRateProfile::new([0.125, 0.625, 0.375], &[0.25, 0.875, 0.5][..order]).unwrap()
}
fn controls(gain: u32, delay: usize) -> HighBandControls {
    HighBandControls::new(gain, delay).unwrap()
}
fn analysis_state(p: &Analysis96, ch: usize) -> Vec<u32> {
    p.filters[ch]
        .iter()
        .flat_map(|f| f.history)
        .chain([p.odd[ch]])
        .map(f32::to_bits)
        .collect()
}
fn synthesis_state(p: &Synthesis96, ch: usize) -> Vec<u32> {
    let d = &p.delay[ch];
    p.filters[ch]
        .iter()
        .flat_map(|f| f.history)
        .map(f32::to_bits)
        .chain([
            d.write as u32,
            d.read as u32,
            p.controls.delay as u32,
            d.filled as u32,
        ])
        .chain(d.ring.iter().map(|v| v.to_bits()))
        .collect()
}

#[test]
fn profiles_and_controls_reject_invalid_data() {
    for order in [2, 3] {
        let p = profile(order);
        let mut bytes = b"BHPXMR01".to_vec();
        for w in [96000, order as u32] {
            bytes.extend(w.to_le_bytes());
        }
        for v in p.coefficients[0].iter().chain(&p.coefficients[1][..order]) {
            bytes.extend(v.to_le_bytes());
        }
        assert!(MultiRateProfile::from_bytes(&bytes).is_ok());
        for length in 0..bytes.len() {
            assert!(MultiRateProfile::from_bytes(&bytes[..length]).is_err());
        }
        let mut extra = bytes.clone();
        extra.extend([0; 4]);
        assert!(MultiRateProfile::from_bytes(&extra).is_err());
        for offset in [0, 8, 12] {
            let mut wrong = bytes.clone();
            wrong[offset] ^= 1;
            assert!(MultiRateProfile::from_bytes(&wrong).is_err());
        }
        for i in 16..bytes.len() / 4 * 4 {
            if i % 4 != 0 {
                continue;
            }
            for v in [f32::NAN, f32::INFINITY, 1., -1.] {
                let mut wrong = bytes.clone();
                wrong[i..i + 4].copy_from_slice(&v.to_le_bytes());
                assert!(MultiRateProfile::from_bytes(&wrong).is_err());
            }
        }
    }
    assert!(MultiRateProfile::new([0.; 3], &[0.]).is_err());
    assert!(HighBandControls::new(0x80000000, 0).is_err());
    assert!(HighBandControls::new(0, 2365).is_err());
}

#[test]
fn two_and_three_pole_reference_and_dormant_word() {
    for order in [2, 3] {
        let p = profile(order);
        let mut f = Allpass::default();
        let mut z = [0_f64; 3];
        for i in 0..4096 {
            let x = if i == 0 { 1. } else { 0. };
            let mut reference = x as f64;
            for (k, s) in p.coefficients[1][..order].iter().zip(&mut z) {
                let y = *k as f64 * reference + *s;
                *s = reference - *k as f64 * y;
                reference = y;
            }
            assert!((p.step(&mut f, 1, x) as f64 - reference).abs() < 1e-6);
        }
    }
    let mut f = Allpass {
        history: [0., 0., 0., 0.75],
    };
    profile(2).step(&mut f, 1, 1.);
    assert_eq!(f.history[3], 0.75);
}

#[test]
fn dc_channel_isolation_clone_and_reset() {
    for order in [2, 3] {
        let p = profile(order);
        let mut a = Analysis96::new(p.clone());
        let mut s = Synthesis96::new(p, controls(i32::MAX as u32, 0));
        let mut input = [0.; HIGH_FRAMES * 2];
        for i in 0..HIGH_FRAMES {
            input[i * 2] = 0.25;
        }
        let mut low = [123.; LOW_FRAMES * 2 + 3];
        let mut high = low;
        let mut out = [123.; HIGH_FRAMES * 2 + 3];
        for _ in 0..16 {
            a.process_into(&input, &mut low, &mut high).unwrap();
            s.process_into(&low[..512], &high[..512], &mut out).unwrap();
        }
        for i in 0..HIGH_FRAMES {
            assert!((out[i * 2] - 0.25).abs() < 1e-6);
            assert_eq!(out[i * 2 + 1], 0.);
        }
        assert_eq!(low[512..], [123.; 3]);
        assert_eq!(high[512..], [123.; 3]);
        assert_eq!(out[1024..], [123.; 3]);
        let mut cloned_a = a.clone();
        let mut cloned_s = s.clone();
        let mut other = [0.; 1024];
        a.process_into(&[0.; 1024], &mut low, &mut high).unwrap();
        let mut l = [0.; 512];
        let mut h = l;
        cloned_a.process_into(&[0.; 1024], &mut l, &mut h).unwrap();
        assert_eq!(low[..512], l);
        assert_eq!(high[..512], h);
        s.process_into(&l, &h, &mut out).unwrap();
        cloned_s.process_into(&l, &h, &mut other).unwrap();
        assert_eq!(out[..1024], other);
        a.reset();
        s.reset();
        let fresh = Synthesis96::new(profile(order), controls(i32::MAX as u32, 0));
        assert_eq!(synthesis_state(&s, 0), synthesis_state(&fresh, 0));
        assert_eq!(analysis_state(&a, 0), vec![0; 9]);
    }
}

#[test]
fn invalid_blocks_preserve_both_outputs_and_histories() {
    let mut a = Analysis96::new(profile(3));
    let mut s = Synthesis96::new(profile(3), controls(1 << 30, 17));
    let mut low = [123.; 512];
    let mut high = low;
    let mut out = [123.; 1024];
    a.process_into(&[0.25; 1024], &mut low, &mut high).unwrap();
    s.process_into(&low, &high, &mut out).unwrap();
    let old_a = analysis_state(&a, 0);
    let old_s = synthesis_state(&s, 0);
    for input in [
        vec![],
        vec![0.; 1023],
        vec![0.; 1025],
        vec![f32::NAN; 1024],
        vec![17.; 1024],
    ] {
        low.fill(123.);
        high.fill(123.);
        assert_eq!(
            a.process_into(&input, &mut low, &mut high),
            Err(Error::Samples)
        );
        assert_eq!(low, [123.; 512]);
        assert_eq!(high, [123.; 512]);
    }
    assert_eq!(
        a.process_into(&[0.; 1024], &mut low[..511], &mut high),
        Err(Error::Buffer)
    );
    for band in [
        vec![],
        vec![0.; 511],
        vec![0.; 513],
        vec![f32::NAN; 512],
        vec![17.; 512],
    ] {
        out.fill(123.);
        assert_eq!(
            s.process_into(&band, &[0.; 512], &mut out),
            Err(Error::Samples)
        );
        assert_eq!(
            s.process_into(&[0.; 512], &band, &mut out),
            Err(Error::Samples)
        );
        assert_eq!(out, [123.; 1024]);
    }
    assert_eq!(
        s.process_into(&[0.; 512], &[0.; 512], &mut out[..1023]),
        Err(Error::Buffer)
    );
    assert_eq!(analysis_state(&a, 0), old_a);
    assert_eq!(synthesis_state(&s, 0), old_s);
}

#[test]
fn high_band_delay_freeze_and_clipping() {
    let mut p = Synthesis96::new(profile(3), controls(i32::MAX as u32, 17));
    let mut output = [0.; 1024];
    p.process_into(&[0.; 512], &[1.; 512], &mut output).unwrap();
    assert_eq!(p.delay[0].write, 256);
    assert_eq!(p.delay[0].filled, 256);
    let ring = p.delay[0].ring.clone();
    p.set_controls(controls(i32::MAX as u32, 0));
    for _ in 0..16 {
        p.process_into(&[8.; 512], &[0.; 512], &mut output).unwrap();
    }
    assert!(output.iter().all(|&v| v == 1.));
    assert_eq!(p.delay[0].ring, ring);
    assert_eq!(p.delay[0].write, 256);
    p.reset();
    assert!(p.delay[0].ring.iter().all(|&v| v == 0.));
    assert_eq!(p.controls.delay, 0);
    for delay in [1, 17, 256, 2304, 2364, 0, 2364] {
        p.set_controls(controls(0, delay));
        p.process_into(&[0.; 512], &[0.; 512], &mut output).unwrap();
        assert!(output.iter().all(|v| v.is_finite()));
    }
}

struct Record<'a> {
    header: &'a [u32],
    before: &'a [u32],
    input: &'a [u32],
    output: &'a [u32],
    after: &'a [u32],
}
fn record<'a>(words: &'a [u32], pos: &mut usize, up: bool) -> Record<'a> {
    let mut take = |n| {
        let out = &words[*pos..*pos + n];
        *pos += n;
        out
    };
    let header = take(11);
    let size = if up { 2554 } else { 9 };
    let before = take(size);
    let input = take(512);
    let output = take(512);
    let after = take(size);
    Record {
        header,
        before,
        input,
        output,
        after,
    }
}
fn interleave(a: &[u32], b: &[u32]) -> Vec<f32> {
    a.iter()
        .zip(b)
        .flat_map(|(&a, &b)| [f32::from_bits(a), f32::from_bits(b)])
        .collect()
}
#[test]
fn private_sdk_multirate_history() {
    let Ok(base) = std::env::var("BAKA_HPX_MULTIRATE_TRACE") else {
        return;
    };
    for up in [false, true] {
        let bytes =
            std::fs::read(format!("{base}.multi-{}", if up { "up" } else { "down" })).unwrap();
        assert!(!bytes.is_empty() && bytes.len().is_multiple_of(4));
        let words: Vec<_> = bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect();
        let mut pos = 0;
        let mut count = 0;
        let mut a = Analysis96::new(profile(3));
        let mut s = Synthesis96::new(profile(3), controls(0, 0));
        while pos < words.len() {
            let left = record(&words, &mut pos, up);
            let right = record(&words, &mut pos, up);
            assert_eq!(left.header[0], 0);
            assert_eq!(right.header[0], 1);
            assert_eq!(left.header[1..], right.header[1..]);
            let c = left.header;
            assert_eq!(c[1], 512);
            let order = c[2] as usize;
            assert!((2..=3).contains(&order));
            let low = std::array::from_fn(|i| f32::from_bits(c[5 + i]));
            let high: Vec<_> = c[8..8 + order].iter().map(|&v| f32::from_bits(v)).collect();
            let p = MultiRateProfile::new(low, &high).unwrap();
            if up {
                s.set_profile(p);
                s.set_controls(controls(c[3], c[4] as usize));
                assert_eq!(synthesis_state(&s, 0), left.before, "beforeL {count}");
                assert_eq!(synthesis_state(&s, 1), right.before, "beforeR {count}");
                let low = interleave(&left.input[..256], &right.input[..256]);
                let high = interleave(&left.input[256..], &right.input[256..]);
                let mut output = [0.; 1024];
                let mut clone = s.clone();
                let mut cloned = [0.; 1024];
                s.process_into(&low, &high, &mut output).unwrap();
                clone.process_into(&low, &high, &mut cloned).unwrap();
                assert_eq!(output.map(f32::to_bits), cloned.map(f32::to_bits));
                for i in 0..512 {
                    assert_eq!(output[i * 2].to_bits(), left.output[i], "outL {count}/{i}");
                    assert_eq!(
                        output[i * 2 + 1].to_bits(),
                        right.output[i],
                        "outR {count}/{i}"
                    );
                }
                assert_eq!(synthesis_state(&s, 0), left.after, "afterL {count}");
                assert_eq!(synthesis_state(&s, 1), right.after, "afterR {count}");
            } else {
                a.set_profile(p);
                assert_eq!(analysis_state(&a, 0), left.before);
                assert_eq!(analysis_state(&a, 1), right.before);
                let input = interleave(left.input, right.input);
                let mut low = [0.; 512];
                let mut high = [0.; 512];
                a.process_into(&input, &mut low, &mut high).unwrap();
                for i in 0..256 {
                    assert_eq!(low[i * 2].to_bits(), left.output[i], "lowL {count}/{i}");
                    assert_eq!(low[i * 2 + 1].to_bits(), right.output[i]);
                    assert_eq!(high[i * 2].to_bits(), left.output[i + 256]);
                    assert_eq!(high[i * 2 + 1].to_bits(), right.output[i + 256]);
                }
                assert_eq!(analysis_state(&a, 0), left.after);
                assert_eq!(analysis_state(&a, 1), right.after);
            }
            count += 1;
        }
        assert!(count > 0);
        assert_eq!(pos, words.len());
    }
}
