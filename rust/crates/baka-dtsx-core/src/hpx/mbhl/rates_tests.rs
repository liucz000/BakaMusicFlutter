use super::*;

fn profile_bytes(rate: u32) -> Vec<u8> {
    let mut b = b"BHPXMB02".to_vec();
    for word in [rate, 0, 1, 1, 1_f32.to_bits(), 1_f32.to_bits()] {
        b.extend(word.to_le_bytes());
    }
    for _ in 0..4 {
        for f in [0_f32, 0., 1., 0., 0.] {
            b.extend(f.to_le_bytes());
        }
    }
    for _ in 0..4 {
        b.extend(b"BHPXLM02");
        for word in [rate, 37, 37] {
            b.extend(word.to_le_bytes());
        }
        let mut raw = [1_f32.to_bits(); 17];
        raw[0] = 1;
        raw[5] = 1;
        raw[15] = 0;
        for word in raw {
            b.extend(word.to_le_bytes());
        }
    }
    b
}

#[test]
fn rate_profiles_validate_nested_rates_and_exact_extent() {
    for rate in [44100, 48000, 96000] {
        let b = profile_bytes(rate);
        let p = MbhlProfile::from_bytes(&b).unwrap();
        assert_eq!(p.sample_rate(), rate);
        for size in 0..b.len() {
            assert!(MbhlProfile::from_bytes(&b[..size]).is_err());
        }
        let mut invalid = b.clone();
        invalid.push(0);
        assert!(MbhlProfile::from_bytes(&invalid).is_err());
        for offset in [8, 120, 208, 296, 384] {
            let mut invalid = b.clone();
            invalid[offset..offset + 4].copy_from_slice(&32000_u32.to_le_bytes());
            assert!(MbhlProfile::from_bytes(&invalid).is_err());
        }
        for offset in [124, 128, 212, 216, 300, 304, 388, 392] {
            for value in [0_u32, 151] {
                let mut invalid = b.clone();
                invalid[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
                assert!(MbhlProfile::from_bytes(&invalid).is_err());
            }
        }
        let mut invalid = b;
        invalid[120..124]
            .copy_from_slice(&(if rate == 96000 { 48000_u32 } else { 96000_u32 }).to_le_bytes());
        assert!(MbhlProfile::from_bytes(&invalid).is_err());
        let peak = PeakProfile::with_sample_rate([0.5; 4], 0.5, 2., 0, rate).unwrap();
        assert!(MbhlProcessor::new(p.clone()).with_peak(peak).is_ok());
        let other = PeakProfile::with_sample_rate(
            [0.5; 4],
            0.5,
            2.,
            0,
            if rate == 96000 { 48000 } else { 96000 },
        )
        .unwrap();
        assert!(MbhlProcessor::new(p).with_peak(other).is_err());
    }
}

#[test]
fn rate_balance_and_auxiliary_hold_survive_clone_and_reset() {
    for rate in [44100, 48000, 96000] {
        let mut p = MbhlProcessor::new(MbhlProfile::from_bytes(&profile_bytes(rate)).unwrap());
        p.process_in_place(&mut [0.25; 64]).unwrap();
        p.set_balance(10).unwrap();
        p.process_in_place(&mut [0.25; 64]).unwrap();
        assert_eq!(p.balance.history_words()[2], rate / 100 - 32);
        let mut clone = p.clone();
        let mut a = [0.25; 64];
        let mut b = a;
        p.process_in_place(&mut a).unwrap();
        clone.process_in_place(&mut b).unwrap();
        assert_eq!(a, b);
        assert_eq!(p.balance.history_words(), clone.balance.history_words());
        p.reset();
        assert_eq!(p.sample_rate(), rate);
        assert_eq!(p.balance.history_words()[0], rate / 100);
        assert_eq!(p.balance.history_words()[2], 0);
        let fresh = MbhlProcessor::new(MbhlProfile::from_bytes(&profile_bytes(rate)).unwrap());
        for (a, b) in p.limiters.iter().zip(fresh.limiters.iter()) {
            assert_eq!(a.envelope_digest(), b.envelope_digest());
        }
    }
}

#[test]
fn private_sdk_rate_mbhl() {
    let Ok(base) = std::env::var("BAKA_HPX_MBHL_RATE_TRACE") else {
        return;
    };
    let read = |suffix: &str| std::fs::read(format!("{base}.mb-rate-{suffix}")).unwrap();
    let read_words = |suffix: &str| -> Vec<u32> {
        let b = read(suffix);
        assert!(b.len().is_multiple_of(4));
        b.as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect()
    };
    let mut p = MbhlProcessor::new(MbhlProfile::from_bytes(&read("profile")).unwrap())
        .with_peak(PeakProfile::from_bytes(&read("peak")).unwrap())
        .unwrap();
    let input = read_words("input");
    let output = read_words("output");
    let state = read_words("state");
    assert!(!input.is_empty() && input.len().is_multiple_of(64));
    assert_eq!(input.len(), output.len());
    assert_eq!(state.len(), input.len() / 64 * 20);
    for (i, (input, s)) in input
        .as_chunks::<64>()
        .0
        .iter()
        .zip(state.as_chunks::<20>().0.iter())
        .enumerate()
    {
        p.set_peak_mode(s[0]).unwrap();
        p.set_balance(s[1] as i32).unwrap();
        let mut pcm: Vec<_> = input.iter().map(|&x| f32::from_bits(x)).collect();
        let mut cloned = p.clone();
        let mut other = pcm.clone();
        p.process_in_place(&mut pcm).unwrap();
        cloned.process_in_place(&mut other).unwrap();
        assert_eq!(
            pcm.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
            output[i * 64..i * 64 + 64],
            "PCM {i}"
        );
        assert_eq!(pcm, other, "clone {i}");
        for (n, l) in p.limiters.iter().enumerate() {
            let expected = u64::from(s[2 + n * 2]) | (u64::from(s[3 + n * 2]) << 32);
            assert_eq!(l.envelope_digest(), expected, "envelopes {i}/{n}");
        }
        assert_eq!(p.balance.history_words(), s[10..], "balance {i}");
    }
}
