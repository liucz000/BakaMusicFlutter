use super::*;

fn profile(stages: usize, enabled: [bool; 2], bypass: bool, rate: u32) -> AeqProfile {
    AeqProfile::with_sample_rate(
        [
            vec![[-0.5, 0.125, 0.75, 0.2, -0.1]; stages],
            vec![[-0.25, 0.1, 0.5, 0.1, -0.2]; stages],
        ],
        enabled,
        [[0.5, 0.75, 0.8, 0.25]; 2],
        bypass,
        rate,
    )
    .unwrap()
}

#[test]
fn runtime_profile_preserves_history_including_inactive_slots() {
    for rate in [44100, 48000] {
        let original = profile(12, [true; 2], false, rate);
        let mut p = AeqProcessor::new(original.clone());
        let mut input = [0.25; 128];
        p.process_in_place(&mut input).unwrap();
        let before = p.clone();
        let wrong = profile(
            5,
            [true; 2],
            false,
            if rate == 48000 { 44100 } else { 48000 },
        );
        assert_eq!(p.set_profile(wrong), Err(Error::Profile));
        // No active stages, disabled ears and master bypass all freeze history.
        for inactive in [
            profile(0, [true; 2], false, rate),
            profile(12, [false; 2], false, rate),
            profile(12, [true; 2], true, rate),
        ] {
            p.set_profile(inactive).unwrap();
            p.process_in_place(&mut [0.75; 128]).unwrap();
            p.set_profile(original.clone()).unwrap();
            let mut a = [0.; 128];
            let mut b = a;
            p.clone().process_in_place(&mut a).unwrap();
            before.clone().process_in_place(&mut b).unwrap();
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
        }
        // Shrinking freezes the removed stages while the first stage advances.
        p.set_profile(profile(1, [true; 2], false, rate)).unwrap();
        p.process_in_place(&mut [0.125; 128]).unwrap();
        for ear in 0..2 {
            for slot in 1..12 {
                let c = original.filters[ear][slot];
                let mut actual = p.filters[ear][slot].clone();
                let mut expected = before.filters[ear][slot].clone();
                for _ in 0..32 {
                    assert_eq!(
                        actual.sample(0., c).to_bits(),
                        expected.sample(0., c).to_bits()
                    );
                }
            }
        }
        // Starting small can grow to all slots; reset retains the new profile.
        let selected = profile(12, [true, false], false, rate);
        let mut small = AeqProcessor::new(profile(1, [true; 2], false, rate));
        small.set_profile(selected.clone()).unwrap();
        small.process_in_place(&mut [0.5; 128]).unwrap();
        small.reset();
        let mut a = [0.25; 128];
        let mut b = a;
        small.process_in_place(&mut a).unwrap();
        AeqProcessor::new(selected)
            .process_in_place(&mut b)
            .unwrap();
        assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
    }
}

#[test]
#[ignore = "requires local licensed spatial preset AEQ captures"]
fn private_sdk_spatial_aeq_pcm() {
    let base = std::env::var("BAKA_HPX_SPATIAL_TRACE").unwrap();
    let dir = std::path::Path::new(&base).parent().unwrap();
    let events = std::fs::read(dir.join("aeq.events")).unwrap();
    assert!(!events.is_empty() && events.len().is_multiple_of(16));
    let read = |suffix: &str| -> Vec<u32> {
        let bytes = std::fs::read(format!("{base}.{suffix}")).unwrap();
        assert!(bytes.len().is_multiple_of(4));
        bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|w| u32::from_le_bytes(*w))
            .collect()
    };
    let input = read("aeq-input");
    let output = read("aeq-output");
    assert!(!input.is_empty() && input.len().is_multiple_of(512));
    assert_eq!(input.len(), output.len());
    let load = |id: u32| {
        AeqProfile::from_bytes(&std::fs::read(dir.join(format!("aeq-{id}.profile"))).unwrap())
            .unwrap()
    };
    let mut p = AeqProcessor::new(load(0));
    let mut event = 0;
    for block in 0..input.len() / 128 {
        if event < events.len() / 16 {
            let record = &events[event * 16..event * 16 + 16];
            let frame = u64::from_le_bytes(record[..8].try_into().unwrap());
            assert!(frame >= block as u64 * 64);
            if frame == block as u64 * 64 {
                let id = u32::from_le_bytes(record[8..12].try_into().unwrap());
                assert_eq!(&record[12..], &[0; 4]);
                p.set_profile(load(id)).unwrap();
                event += 1;
            }
        }
        let mut pcm: Vec<_> = input[block * 128..block * 128 + 128]
            .iter()
            .map(|&w| f32::from_bits(w))
            .collect();
        p.process_in_place(&mut pcm).unwrap();
        assert_eq!(
            pcm.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
            output[block * 128..block * 128 + 128],
            "AEQ block {block}"
        );
    }
    assert_eq!(event, events.len() / 16);
}
