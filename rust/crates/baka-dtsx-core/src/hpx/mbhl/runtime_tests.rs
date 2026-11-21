use super::*;

pub(in crate::hpx) fn profile(
    rate: u32,
    three_band: bool,
    boost: f32,
    hold: usize,
    delay: u32,
) -> MbhlProfile {
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 1;
    raw[1] = boost.to_bits();
    raw[3] = 0.75_f32.to_bits();
    raw[5] = delay;
    raw[15] = 1;
    MbhlProfile::new(
        MbhlControls {
            master_bypass: false,
            enabled: true,
            three_band,
            output_gain: 0.75,
            bypass_gain: 0.5,
        },
        [[-0.5, 0.125, 0.75, 0.1, -0.1]; 4],
        std::array::from_fn(|_| LimiterProfile::with_sample_rate(raw, hold, 37, rate).unwrap()),
    )
    .unwrap()
}

#[test]
fn updates_keep_histories_and_refresh_only_selected_boosts() {
    for rate in [44100, 48000, 96000] {
        let mut p = MbhlProcessor::new(profile(rate, true, 2., 37, 1));
        p.set_balance(3).unwrap();
        for _ in 0..9 {
            p.process_in_place(&mut [0.75; 64]).unwrap();
        }
        let before = p.clone();
        p.set_profile(profile(rate, false, 0.5, 37, 1)).unwrap();
        assert_eq!(format!("{:?}", p.filters), format!("{:?}", before.filters));
        assert_eq!(p.balance.history_words(), before.balance.history_words());
        for (a, b) in p.limiters.iter().zip(&before.limiters) {
            assert_eq!(a.envelope_digest(), b.envelope_digest());
            assert_eq!(a.boost_bits(), b.boost_bits());
        }
        // Single-band processing freezes the three band histories, but runs output.
        let inactive = p.clone();
        p.process_in_place(&mut [0.25; 64]).unwrap();
        assert_eq!(format!("{:?}", p.filters), format!("{:?}", before.filters));
        for (a, b) in p.limiters[1..].iter().zip(&inactive.limiters[1..]) {
            assert_eq!(format!("{a:?}"), format!("{b:?}"));
        }
        let running = p.limiters[0].boost_bits();
        p.set_profile(profile(rate, true, 4., 3, 1)).unwrap();
        assert_eq!(p.limiters[0].boost_bits(), running);
        assert!(
            p.limiters[1..]
                .iter()
                .all(|p| p.boost_bits() == 4_f32.to_bits())
        );
        let mut cloned = p.clone();
        for _ in 0..20 {
            let mut a = [0.125; 64];
            let mut b = a;
            p.process_in_place(&mut a).unwrap();
            cloned.process_in_place(&mut b).unwrap();
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        }
        p.reset();
        let mut fresh = MbhlProcessor::new(profile(rate, true, 4., 3, 1));
        fresh.set_balance(3).unwrap();
        let mut a = [0.25; 64];
        let mut b = a;
        p.process_in_place(&mut a).unwrap();
        fresh.process_in_place(&mut b).unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }
}

#[test]
fn updates_before_start_after_bypass_and_invalid_extents_are_atomic() {
    let mut p = MbhlProcessor::new(profile(48000, true, 2., 37, 1));
    let mut bypass = profile(48000, true, 3., 37, 1);
    bypass.controls.master_bypass = true;
    p.set_profile(bypass).unwrap();
    p.process_in_place(&mut [0.25; 64]).unwrap();
    assert!(!p.started);
    p.set_profile(profile(48000, false, 0.5, 37, 1)).unwrap();
    assert_eq!(p.limiters[0].boost_bits(), 0.5_f32.to_bits());
    p.process_in_place(&mut [0.25; 64]).unwrap();
    let saved = format!("{p:?}");
    for invalid in [
        profile(44100, true, 4., 3, 1),
        profile(48000, true, 4., 3, 2),
    ] {
        assert_eq!(p.set_profile(invalid), Err(Error::Profile));
        assert_eq!(format!("{p:?}"), saved);
    }
}

#[test]
#[ignore = "requires local licensed public spatial MBHL captures"]
fn private_sdk_spatial_mbhl_pcm() {
    let base = std::env::var("BAKA_HPX_SPATIAL_TRACE").unwrap();
    let read = |suffix: &str| std::fs::read(format!("{base}.mbhl-{suffix}")).unwrap();
    let words = |suffix: &str| -> Vec<u32> {
        let bytes = read(suffix);
        assert!(bytes.len().is_multiple_of(4));
        bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|w| u32::from_le_bytes(*w))
            .collect()
    };
    let events = read("events");
    assert!(!events.is_empty() && events.len().is_multiple_of(16));
    let load = |id: u32| MbhlProfile::from_bytes(&read(&format!("profile-{id}"))).unwrap();
    let mut p = MbhlProcessor::new(load(0));
    let input = words("input");
    let output = words("output");
    let state = words("state");
    assert!(!input.is_empty() && input.len().is_multiple_of(64));
    assert_eq!(input.len(), output.len());
    assert_eq!(state.len(), input.len() / 64 * 23);
    let mut event = 0;
    for (block, (input, s)) in input
        .as_chunks::<64>()
        .0
        .iter()
        .zip(state.as_chunks::<23>().0.iter())
        .enumerate()
    {
        if event < events.len() / 16 {
            let record = &events[event * 16..event * 16 + 16];
            let frame = u64::from_le_bytes(record[..8].try_into().unwrap());
            assert!(frame >= block as u64 * 32);
            if frame == block as u64 * 32 {
                let id = u32::from_le_bytes(record[8..12].try_into().unwrap());
                assert_eq!(id as usize, event);
                if event != 0 {
                    p.set_profile(load(id)).unwrap();
                }
                event += 1;
            }
        }
        let mut pcm: Vec<_> = input.iter().map(|&w| f32::from_bits(w)).collect();
        p.process_in_place(&mut pcm).unwrap();
        assert_eq!(
            pcm.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
            output[block * 64..block * 64 + 64],
            "MBHL PCM block {block}"
        );
        for (i, limiter) in p.limiters.iter().enumerate() {
            let digest = u64::from(s[i * 3]) | (u64::from(s[i * 3 + 1]) << 32);
            assert_eq!(limiter.envelope_digest(), digest, "envelope {block}/{i}");
            assert_eq!(limiter.boost_bits(), s[i * 3 + 2], "boost {block}/{i}");
        }
        assert_eq!(p.balance.history_words(), s[12..22], "balance {block}");
        assert_eq!(u32::from(p.started), s[22], "started {block}");
    }
    assert_eq!(event, events.len() / 16);
}
