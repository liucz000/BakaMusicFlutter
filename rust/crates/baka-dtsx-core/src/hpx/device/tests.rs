use super::*;
fn controls() -> DeviceControls {
    DeviceControls::from_q30([0, 1, 0, 1 << 29, 1 << 29, 1 << 29]).unwrap()
}
fn profile() -> DeviceProfile {
    DeviceProfile::new(
        [
            vec![[-0.2, 0.04, 0.7, 0.1, -0.1], [0.1, 0., 0.8, 0.2, 0.]],
            vec![[-0.1, 0.02, 0.6, 0.1, 0.05]],
        ],
        [3, 7],
    )
    .unwrap()
}
fn signal() -> Vec<f32> {
    (0..3006)
        .map(|i| {
            if i < 1400 {
                (i % 79) as f32 / 80. - 0.5
            } else {
                0.
            }
        })
        .collect()
}
fn run(p: &mut DeviceProcessor, x: &[f32], block: usize) -> Vec<f32> {
    let mut y = x.to_vec();
    for chunk in y.chunks_mut(block * 2) {
        p.process_in_place(chunk).unwrap();
    }
    y
}
#[test]
fn independent_delayed_difference_equations_and_chunks() {
    let x = signal();
    let p = profile();
    let mut expected = vec![0.; x.len()];
    for ear in 0..2 {
        let mut y: Vec<f64> = x
            .iter()
            .skip(ear)
            .step_by(2)
            .map(|&v| f64::from(v) * 0.5)
            .collect();
        y.rotate_right(p.delay[ear]);
        y[..p.delay[ear]].fill(0.);
        for c in &p.filters[ear][..p.stages[ear]] {
            let [a1, a2, b0, b1, b2] = c.map(f64::from);
            let mut h = [0.; 4];
            for v in &mut y {
                let z = b0 * *v + b1 * h[0] + b2 * h[1] - a1 * h[2] - a2 * h[3];
                h = [*v, h[0], z, h[2]];
                *v = z;
            }
        }
        for (i, y) in y.into_iter().enumerate() {
            expected[i * 2 + ear] = y * 0.5;
        }
    }
    for block in [1, 7, 256, 1024] {
        let actual = run(&mut DeviceProcessor::new(p.clone(), controls()), &x, block);
        let err = actual
            .iter()
            .zip(&expected)
            .map(|(&a, &b)| (f64::from(a) - b).abs())
            .fold(0., f64::max);
        assert!(err < 2e-8, "{block} {err}");
    }
}
#[test]
fn history_reset_clone_bypass_and_invalid_input_atomicity() {
    let x = signal();
    let mut a = DeviceProcessor::new(profile(), controls());
    run(&mut a, &x[..334], 17);
    let mut b = a.clone();
    let mut bad = [f32::INFINITY; 2];
    assert_eq!(a.process_in_place(&mut bad), Err(Error::Samples));
    assert_eq!(bad, [f32::INFINITY; 2]);
    assert_eq!(run(&mut a, &x[334..], 256), run(&mut b, &x[334..], 256));
    a.reset();
    assert_eq!(
        run(&mut a, &x, 256),
        run(&mut DeviceProcessor::new(profile(), controls()), &x, 256)
    );
    let mut raw = controls().raw;
    raw[0] = 1;
    assert_eq!(
        run(
            &mut DeviceProcessor::new(profile(), DeviceControls::from_q30(raw).unwrap()),
            &x,
            256
        ),
        x
    );
    raw[0] = 0;
    raw[1] = 0;
    assert_eq!(
        run(
            &mut DeviceProcessor::new(profile(), DeviceControls::from_q30(raw).unwrap()),
            &x,
            256
        ),
        x.iter().map(|v| v * 0.5).collect::<Vec<_>>()
    );
}
#[test]
fn profile_and_control_limits() {
    assert!(DeviceProfile::new([vec![[-2., 1., 1., 0., 0.]], vec![]], [0, 0]).is_err());
    assert!(DeviceProfile::new([vec![], vec![]], [1025, 0]).is_err());
    for raw in [
        [2, 1, 0, 0, 0, 1 << 30],
        [0, 2, 0, 0, 0, 1 << 30],
        [0, 1, 0, 0, 0, 0],
    ] {
        assert!(DeviceControls::from_q30(raw).is_err());
    }
    let mut bytes = b"BHPXDV01".to_vec();
    for n in [48000_u32, 1, 0, 3, 7] {
        bytes.extend(n.to_le_bytes());
    }
    for f in [-0.2_f32, 0.04, 0.7, 0.1, -0.1] {
        bytes.extend(f.to_le_bytes());
    }
    assert!(DeviceProfile::from_bytes(&bytes).is_ok());
    for i in [8, 12, 16, 20, 24, 28] {
        let mut bad = bytes.clone();
        bad[i..i + 4].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(DeviceProfile::from_bytes(&bad).is_err());
    }
    bytes.push(0);
    assert!(DeviceProfile::from_bytes(&bytes).is_err());
}

#[test]
fn rate_identity_survives_clone_reset_and_serialization() {
    assert_eq!(profile().sample_rate(), 48000);
    for rate in [44100_u32, 48000] {
        let p = profile();
        let p = DeviceProfile::with_sample_rate(
            std::array::from_fn(|ear| p.filters[ear][..p.stages[ear]].to_vec()),
            p.delay,
            rate,
        )
        .unwrap();
        let mut bytes = b"BHPXDV01".to_vec();
        for word in [
            rate,
            p.stages[0] as u32,
            p.stages[1] as u32,
            p.delay[0] as u32,
            p.delay[1] as u32,
        ] {
            bytes.extend(word.to_le_bytes());
        }
        for c in (0..2).flat_map(|ear| p.filters[ear][..p.stages[ear]].iter()) {
            for word in c {
                bytes.extend(word.to_le_bytes());
            }
        }
        let mut a = DeviceProcessor::new(DeviceProfile::from_bytes(&bytes).unwrap(), controls());
        let x = signal();
        run(&mut a, &x[..334], 17);
        let mut b = a.clone();
        assert_eq!(a.sample_rate(), rate);
        assert_eq!(b.sample_rate(), rate);
        assert_eq!(run(&mut a, &x[334..], 256), run(&mut b, &x[334..], 256));
        a.reset();
        assert_eq!(a.sample_rate(), rate);
        assert_eq!(
            run(&mut a, &x, 256),
            run(&mut DeviceProcessor::new(p, controls()), &x, 256)
        );
    }
    for rate in [0, 32000, 88200, 96000, u32::MAX] {
        assert!(DeviceProfile::with_sample_rate([vec![], vec![]], [0; 2], rate).is_err());
    }
}

#[test]
#[ignore = "requires local licensed APP device captures"]
fn private_sdk_app_device_pcm() {
    let base = std::env::var("BAKA_HPX_DEVICE_APP_TRACE").unwrap();
    let profile =
        DeviceProfile::from_bytes(&std::fs::read(format!("{base}.device-app-profile")).unwrap())
            .unwrap();
    let read = |name| -> Vec<u32> {
        let bytes = std::fs::read(format!("{base}.device-app-{name}")).unwrap();
        assert!(bytes.len().is_multiple_of(4));
        bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|x| u32::from_le_bytes(*x))
            .collect()
    };
    let input = read("input");
    let output = read("output");
    let controls = read("controls");
    assert!(!input.is_empty() && input.len().is_multiple_of(512));
    assert_eq!(input.len(), output.len());
    let blocks = input.len() / 512;
    assert_eq!(controls.len(), blocks * 6);
    let mut processor = DeviceProcessor::new(
        profile,
        DeviceControls::from_q30(controls[..6].try_into().unwrap()).unwrap(),
    );
    for block in 0..blocks {
        processor.controls =
            DeviceControls::from_q30(controls[block * 6..block * 6 + 6].try_into().unwrap())
                .unwrap();
        let mut pcm: Vec<_> = input[block * 512..block * 512 + 512]
            .iter()
            .map(|&x| f32::from_bits(x))
            .collect();
        processor.process_validated(&mut pcm);
        assert_eq!(
            pcm.iter().map(|x| x.to_bits()).collect::<Vec<_>>(),
            output[block * 512..block * 512 + 512],
            "device block {block}"
        );
    }
}

#[test]
#[ignore = "requires licensed playback-time SDK device capture"]
fn private_sdk_runtime_device_pcm() {
    let base = std::env::var("BAKA_HPX_DEVICE_APP_TRACE").unwrap();
    let dir = std::path::Path::new(&base).parent().unwrap();
    let rate = u32::from_le_bytes(
        std::fs::read(dir.join("device.input-rate"))
            .unwrap()
            .try_into()
            .unwrap(),
    );
    assert!(matches!(rate, 44100 | 48000 | 96000));
    let step = if rate == 96000 { 512 } else { 256 };
    let models: [DeviceProfile; 3] = std::array::from_fn(|i| {
        DeviceProfile::from_bytes(
            &std::fs::read(dir.join(format!("device-model-{i}.profile"))).unwrap(),
        )
        .unwrap()
    });
    let events = std::fs::read(dir.join("device.events")).unwrap();
    assert!(!events.is_empty() && events.len().is_multiple_of(36));
    let read = |name| -> Vec<u32> {
        let bytes = std::fs::read(format!("{base}.device-app-{name}")).unwrap();
        assert!(bytes.len().is_multiple_of(4));
        bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|b| u32::from_le_bytes(*b))
            .collect()
    };
    let input = read("input");
    let output = read("output");
    let controls = read("controls");
    assert!(!input.is_empty() && input.len().is_multiple_of(512));
    assert_eq!(input.len(), output.len());
    assert_eq!(controls.len(), input.len() / 512 * 6);
    let mut p = DeviceProcessor::new(
        models[0].clone(),
        DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30]).unwrap(),
    );
    let mut event = 0;
    for block in 0..input.len() / 512 {
        if event < events.len() / 36 {
            let bytes = &events[event * 36..event * 36 + 36];
            let frame = u64::from_le_bytes(bytes[..8].try_into().unwrap());
            if frame == block as u64 * step {
                let model = u32::from_le_bytes(bytes[8..12].try_into().unwrap());
                if model != u32::MAX {
                    p.set_profile(models[model as usize].clone()).unwrap();
                }
                let raw = std::array::from_fn(|i| {
                    u32::from_le_bytes(bytes[12 + i * 4..16 + i * 4].try_into().unwrap())
                });
                p.set_controls(DeviceControls::from_q30(raw).unwrap());
                event += 1;
            }
        }
        assert_eq!(p.controls().words(), &controls[block * 6..block * 6 + 6]);
        let mut pcm: Vec<_> = input[block * 512..block * 512 + 512]
            .iter()
            .map(|&v| f32::from_bits(v))
            .collect();
        p.process_validated(&mut pcm);
        assert_eq!(
            pcm.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
            output[block * 512..block * 512 + 512],
            "runtime block {block}"
        );
    }
    assert_eq!(event, events.len() / 36);
}

#[test]
fn model_switch_keeps_inactive_filter_slots_but_clears_delay_rings() {
    let mut p = DeviceProcessor::new(profile(), controls());
    let x = signal();
    run(&mut p, &x[..512], 256);
    let old = p.clone();
    let wrong = DeviceProfile::with_sample_rate([vec![], vec![]], [0; 2], 44100).unwrap();
    assert_eq!(p.set_profile(wrong), Err(Error::Profile));
    assert_eq!(
        run(&mut p.clone(), &x[512..1024], 256),
        run(&mut old.clone(), &x[512..1024], 256)
    );
    let slots = format!("{:?}", p.filters);
    p.set_profile(DeviceProfile::new([vec![], vec![]], [0; 2]).unwrap())
        .unwrap();
    assert_eq!(format!("{:?}", p.filters), slots);
    assert!(p.delays.iter().all(|r| r.iter().all(|&x| x == 0.)));
    run(&mut p, &x[512..1024], 256);
    assert_eq!(format!("{:?}", p.filters), slots);
    p.set_profile(profile()).unwrap();
    assert_eq!(format!("{:?}", p.filters), slots);
    let controls = p.controls();
    p.set_controls(controls);
    assert_eq!(format!("{:?}", p.filters), slots);
    let reference = p.clone();
    assert_eq!(
        run(&mut p, &x[1024..], 256),
        run(&mut reference.clone(), &x[1024..], 256)
    );
    p.reset();
    assert_eq!(p.controls(), controls);
    assert_eq!(
        run(&mut p, &x, 256),
        run(&mut DeviceProcessor::new(profile(), controls), &x, 256)
    );
}
