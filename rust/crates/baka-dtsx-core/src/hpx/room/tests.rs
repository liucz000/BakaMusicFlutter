use super::*;
#[path = "model_tests.rs"]
mod model_tests;

fn scanned_route_sample(
    values: &[f32; 32],
    mask: u32,
    gains: &[f32],
    routes: &mut [f32],
    dry: &mut [f32],
    sample: usize,
) {
    let mut route = 0;
    for (bit, &value) in values.iter().enumerate() {
        if mask & (1 << bit) != 0 {
            routes[route * BLOCK_FRAMES + sample] = value;
            for ear in 0..2 {
                let gain = gains[route * 2 + ear];
                if gain != 0. {
                    dry[sample * 2 + ear] += value * gain;
                }
            }
            route += 1;
        }
    }
}

#[test]
fn active_routes_preserve_scanned_pcm_bits_and_dry_accumulation() {
    for mask in [6u32, 7, 0x3f, 0x787, 0x180a7, 0x1fff8006, 0x80000006] {
        let active: Vec<_> = (0..32).filter(|&bit| mask & (1 << bit) != 0).collect();
        let gains: Vec<_> = (0..active.len() * 2)
            .map(|i| [0., -0., 0.17, -0.31, 1., f32::MIN_POSITIVE][i % 6])
            .collect();
        let mut original_routes = vec![0.; active.len() * BLOCK_FRAMES];
        let mut prepared_routes = original_routes.clone();
        let mut original_dry = vec![0.; BLOCK_FRAMES * 2];
        let mut prepared_dry = original_dry.clone();
        for sample in 0..BLOCK_FRAMES {
            let values = std::array::from_fn(|bit| {
                if sample % 11 == 0 {
                    -0.
                } else {
                    ((sample * 7919 + bit * 13) % 65537) as f32 / 32768. - 1.
                }
            });
            scanned_route_sample(
                &values,
                mask,
                &gains,
                &mut original_routes,
                &mut original_dry,
                sample,
            );
            route_sample(
                &values,
                &active,
                &gains,
                &mut prepared_routes,
                &mut prepared_dry,
                sample,
            );
        }
        for (a, b) in original_routes
            .iter()
            .chain(&original_dry)
            .zip(prepared_routes.iter().chain(&prepared_dry))
        {
            assert_eq!(a.to_bits(), b.to_bits(), "mask={mask:x}");
        }
    }
}

#[test]
#[ignore = "manual release host timing; not a device benchmark"]
fn active_route_measurement() {
    use std::{hint::black_box, time::Instant};
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround71,
        OutputLayout::Surround514,
    ] {
        let profile = profile(layout, false);
        let active: Vec<_> = (0..32)
            .filter(|&bit| profile.mask & (1 << bit) != 0)
            .collect();
        let values: [f32; 32] = std::array::from_fn(|i| i as f32 / 32. - 0.5);
        let mut routes = vec![0.; active.len() * BLOCK_FRAMES];
        let mut dry = vec![0.; BLOCK_FRAMES * 2];
        let mut measure = |prepared| {
            let start = Instant::now();
            for _ in 0..1000 {
                dry.fill(0.);
                for sample in 0..BLOCK_FRAMES {
                    if prepared {
                        route_sample(
                            black_box(&values),
                            black_box(&active),
                            &profile.dry,
                            &mut routes,
                            &mut dry,
                            sample,
                        );
                    } else {
                        scanned_route_sample(
                            black_box(&values),
                            black_box(profile.mask),
                            &profile.dry,
                            &mut routes,
                            &mut dry,
                            sample,
                        );
                    }
                }
                black_box((&routes, &dry));
            }
            start.elapsed().as_micros()
        };
        let mut before = Vec::new();
        let mut after = Vec::new();
        for round in 0..10 {
            let (a, b) = if round % 2 == 0 {
                (measure(false), measure(true))
            } else {
                let b = measure(true);
                (measure(false), b)
            };
            if round >= 3 {
                before.push(a);
                after.push(b);
            }
        }
        before.sort_unstable();
        after.sort_unstable();
        eprintln!(
            "HPX routing {layout:?} runs=1000 blocks=256 medianUs: scanned={} prepared={}",
            before[3], after[3]
        );
    }
}

#[test]
fn runtime_bypass_freezes_history_and_reset_keeps_selected_controls() {
    let layout = OutputLayout::Surround51;
    let base = controls();
    let mut p = RoomProcessor::new(profile(layout, false), layout, base).unwrap();
    let x = signal(6, 256);
    let mut out = [0.; 512];
    p.process_into(&x, &mut out).unwrap();
    let mut paused = p.clone();
    for slot in [0, 4] {
        let mut c = base.q30();
        c[slot] = if slot == 0 { 1 } else { 0 };
        p.set_controls(RoomControls::from_q30(c).unwrap());
        p.process_into(&x, &mut out).unwrap();
    }
    p.set_controls(base);
    p.process_into(&x, &mut out).unwrap();
    let mut expected = [0.; 512];
    paused.process_into(&x, &mut expected).unwrap();
    assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
    let mut selected = base.q30();
    selected[1] = 1 << 29;
    let selected = RoomControls::from_q30(selected).unwrap();
    p.set_controls(selected);
    p.reset();
    assert_eq!(p.controls(), selected);
    p.process_into(&x, &mut out).unwrap();
    RoomProcessor::new(profile(layout, false), layout, selected)
        .unwrap()
        .process_into(&x, &mut expected)
        .unwrap();
    assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
}

#[test]
fn runtime_adapter_updates_preserve_pending_pcm_and_reject_partial_or_finished_input() {
    let layout = OutputLayout::Stereo;
    let p = RoomProcessor::new(profile(layout, true), layout, controls()).unwrap();
    let x = signal(2, 256);
    let mut r = RoomRenderer::new(p.clone());
    let mut out = [0.; 512];
    r.process_into(&x, &mut out).unwrap();
    let mut expected = [0.; 512];
    p.clone().process_into(&x, &mut expected).unwrap();
    let mut raw = controls().q30();
    raw[0] = 1;
    let bypass = RoomControls::from_q30(raw).unwrap();
    r.set_controls(bypass).unwrap();
    r.process_into(&x[..34], &mut out).unwrap();
    assert_eq!(&out[..34], &expected[..34]);
    let mut clone = r.clone();
    assert_eq!(r.set_controls(controls()), Err(Error::Buffer));
    let mut a = [0.; 512];
    let mut b = a;
    r.process_into(&x[34..], &mut a).unwrap();
    clone.process_into(&x[34..], &mut b).unwrap();
    assert_eq!(a, b);
    assert_eq!(&a[..478], &expected[34..]);
    r.finish();
    assert_eq!(r.set_controls(controls()), Err(Error::Finished));
    assert_eq!(r.drain_into(&mut out).unwrap(), 256);
    assert_eq!(out.as_slice(), x.as_slice());
}

#[test]
fn seven_one_requires_rear_and_side_routes_and_preserves_lfe() {
    let layout = OutputLayout::Surround71;
    assert_eq!(speaker_bits(layout), &[1, 2, 0, 5, 7, 8, 9, 10]);
    let p = profile(layout, false);
    let mut incomplete = p.clone();
    incomplete.mask &= !(1 << 10);
    assert!(matches!(
        RoomProcessor::new(incomplete, layout, controls()),
        Err(Error::Profile)
    ));
    for channel in 0..8 {
        let mut processor = RoomProcessor::new(p.clone(), layout, controls()).unwrap();
        let mut input = vec![0.; 256 * 8];
        input[channel] = 1.;
        let mut out = [0.; 512];
        processor.process_into(&input, &mut out).unwrap();
        assert!(out.iter().any(|v| *v != 0.), "channel {channel} lost");
        let mut clone = processor.clone();
        let mut a = [0.; 512];
        let mut b = a;
        processor.process_into(&vec![0.; 256 * 8], &mut a).unwrap();
        clone.process_into(&vec![0.; 256 * 8], &mut b).unwrap();
        assert_eq!(a, b);
    }
}

pub(in crate::hpx) fn controls() -> RoomControls {
    RoomControls::from_q30([
        0,
        1 << 30,
        1 << 30,
        0,
        1,
        1 << 30,
        1,
        1 << 29,
        1 << 29,
        1 << 30,
        1 << 30,
        1 << 30,
    ])
    .unwrap()
}
pub(in crate::hpx) fn profile(layout: OutputLayout, virtual_center: bool) -> RoomProfile {
    let mask = speaker_bits(layout).iter().fold(0, |m, b| m | (1 << b)) | u32::from(virtual_center);
    let n = mask.count_ones() as usize;
    let mut ir = vec![0.; n * 2 * 2];
    for route in 0..n {
        for ear in 0..2 {
            ir[(route * 2 + ear) * 2 + 1] = (route + ear + 1) as f32 * 0.025;
        }
    }
    RoomProfile {
        sample_rate: 48000,
        mask,
        taps: 2,
        virtual_center,
        center_gain: 0.7,
        residual_gain: 0.3,
        focus: [-0.25, 0.8, -0.4],
        reverb: None,
        dry: (0..n * 2).map(|i| (i + 1) as f32 * 0.01).collect(),
        ir,
    }
}
fn signal(ch: usize, n: usize) -> Vec<f32> {
    (0..n * ch)
        .map(|i| ((i * 13 % 73) as f32 - 36.) / 100.)
        .collect()
}
fn run(p: &mut RoomRenderer, x: &[f32], chunk: usize) -> Vec<f32> {
    let ch = p.input_layout().channels();
    let mut result = Vec::new();
    let mut out = vec![0.; chunk * 2];
    for block in x.chunks(chunk * ch) {
        let n = p.process_into(block, &mut out).unwrap();
        result.extend_from_slice(&out[..n * 2]);
    }
    result
}
#[test]
fn independent_focus_virtual_center_dry_and_fir_reference() {
    for layout in [
        OutputLayout::Stereo,
        OutputLayout::Surround51,
        OutputLayout::Surround71,
        OutputLayout::Surround514,
    ] {
        for virtual_center in [false, true] {
            let p = profile(layout, virtual_center);
            let c = controls();
            let ch = layout.channels();
            let x = signal(ch, 512);
            let mut room = RoomProcessor::new(p.clone(), layout, c).unwrap();
            let mut out = vec![0.; 1024];
            for (x, y) in x.chunks(ch * 256).zip(out.chunks_mut(512)) {
                room.process_into(x, y).unwrap();
            }
            let mut hx = 0.;
            let mut hy = 0.;
            let mut last = [0.; 32];
            let mut expected = Vec::new();
            for frame in x.chunks(ch) {
                let mut v = [0.; 32];
                for i in 0..ch {
                    v[speaker_bits(layout)[i] as usize] =
                        f64::from(frame[i]) * f64::from(c.input_gain());
                }
                if ch == 2 && virtual_center {
                    let mid = (v[1] + v[2]) * 0.5;
                    let side = (v[1] - v[2]) * 0.5;
                    v[0] = mid * 0.7;
                    v[1] = side + mid * 0.3;
                    v[2] = mid * 0.3 - side;
                } else {
                    let z = if ch == 2 { (v[1] + v[2]) * 0.5 } else { v[0] };
                    let y = 0.8 * z - 0.4 * hx + 0.25 * hy;
                    hx = z;
                    hy = y;
                    let f = z + y * 0.5;
                    if ch == 2 {
                        v[1] += f * 0.5;
                        v[2] += f * 0.5;
                    } else {
                        v[0] = f;
                    }
                }
                for ear in 0..2 {
                    let mut sum = 0.;
                    let mut r = 0;
                    for bit in 0..32 {
                        if p.mask & (1 << bit) != 0 {
                            sum += v[bit] * f64::from(p.dry[r * 2 + ear])
                                + last[bit] * f64::from(p.ir[(r * 2 + ear) * 2 + 1]);
                            r += 1;
                        }
                    }
                    expected.push(sum);
                }
                last = v;
            }
            let error = out
                .iter()
                .zip(expected)
                .map(|(&a, b)| (f64::from(a) - b).abs())
                .fold(0., f64::max);
            assert!(error < 2e-7, "{layout:?} {virtual_center} {error}");
        }
    }
}
#[test]
fn adapter_latency_exact_drain_clone_reset_and_atomic_errors() {
    let layout = OutputLayout::Surround514;
    let x = signal(10, 2051);
    let core = RoomProcessor::new(profile(layout, false), layout, controls()).unwrap();
    let mut reference = RoomRenderer::new(core.clone());
    let mut expected = run(&mut reference, &x, 256);
    reference.finish();
    let mut tail = [0.; 512];
    assert_eq!(reference.drain_into(&mut tail).unwrap(), 256);
    expected.extend(tail);
    assert_eq!(&expected[..512], &[0.; 512]);
    assert_eq!(expected.len(), (2051 + 256) * 2);
    for chunk in [1, 7, 255, 1024] {
        let mut p = RoomRenderer::new(core.clone());
        let mut actual = run(&mut p, &x, chunk);
        p.finish();
        let mut tail = [0.; 14];
        loop {
            let n = p.drain_into(&mut tail).unwrap();
            if n == 0 {
                break;
            }
            actual.extend_from_slice(&tail[..n * 2]);
        }
        assert_eq!(expected, actual);
        assert_eq!(p.process_into(&x[..10], &mut tail), Err(Error::Finished));
        p.reset();
        assert_eq!(run(&mut p, &x, chunk), expected[..4102]);
    }
    let mut p = RoomRenderer::new(core);
    run(&mut p, &x[..370], 7);
    let mut clone = p.clone();
    let mut untouched = [42.; 2];
    assert_eq!(
        p.process_into(&[f32::NAN; 10], &mut untouched),
        Err(Error::Samples)
    );
    assert_eq!(untouched, [42.; 2]);
    assert_eq!(run(&mut p, &x[370..], 31), run(&mut clone, &x[370..], 127));
    let mut empty = RoomRenderer::new(clone.processor.clone());
    empty.finish();
    assert_eq!(empty.drain_into(&mut []).unwrap(), 0);
}
#[test]
fn bypass_preserves_left_right_and_excludes_lfe_when_downmixing() {
    let layout = OutputLayout::Surround514;
    let x = signal(10, 256);
    let mut c = controls();
    c.raw[0] = 1;
    let mut p = RoomProcessor::new(profile(layout, false), layout, c).unwrap();
    let mut out = [0.; 512];
    p.process_into(&x, &mut out).unwrap();
    for (x, y) in x.chunks(10).zip(out.chunks(2)) {
        assert_eq!(&x[..2], y);
    }
    c.raw[0] = 0;
    c.raw[4] = 0;
    let mut p = RoomProcessor::new(profile(layout, false), layout, c).unwrap();
    let mut lfe = vec![0.; 2560];
    for f in lfe.chunks_mut(10) {
        f[3] = 1.;
    }
    p.process_into(&lfe, &mut out).unwrap();
    assert_eq!(out, [0.; 512]);
}
#[test]
fn rejects_malformed_profiles_controls_and_layouts() {
    assert!(RoomProfile::from_bytes(&[]).is_err());
    let mut c = controls().raw;
    for slot in [0, 4, 6] {
        c[slot] = 2;
        assert!(RoomControls::from_q30(c).is_err());
        c = controls().raw;
    }
    c[2] = 0;
    assert!(RoomControls::from_q30(c).is_err());
    assert!(
        RoomProcessor::new(
            profile(OutputLayout::Stereo, false),
            OutputLayout::Surround51,
            controls()
        )
        .is_err()
    );
    let mut p = RoomProcessor::new(
        profile(OutputLayout::Stereo, false),
        OutputLayout::Stereo,
        controls(),
    )
    .unwrap();
    let mut out = [13.; 512];
    assert!(p.process_into(&[0.; 510], &mut out).is_err());
    assert_eq!(out, [13.; 512]);
}

#[test]
fn profile_extent_and_finite_stable_coefficients_are_checked() {
    let mut bytes = b"BHPXRM01".to_vec();
    for word in [48000_u32, 6, 2, 1] {
        bytes.extend(word.to_le_bytes());
    }
    for f in [0.7_f32, 0.3, -0.25, 0.8, -0.4] {
        bytes.extend(f.to_le_bytes());
    }
    bytes.extend(b"BHPRVB01");
    bytes.extend(48000_u32.to_le_bytes());
    for f in [-3_f32, 2.] {
        bytes.extend(f.to_le_bytes());
    }
    bytes.extend(400_u32.to_le_bytes());
    for i in 0..9 {
        for f in [
            0_f32,
            0.,
            if (3..7).contains(&i) { 0.5 } else { 1. },
            0.,
            0.,
        ] {
            bytes.extend(f.to_le_bytes());
        }
    }
    for _ in 0..4 {
        bytes.extend(0.5_f32.to_le_bytes());
    }
    for n in [31_u32, 47, 59, 71] {
        bytes.extend(n.to_le_bytes());
    }
    for _ in 0..12 {
        bytes.extend(0.1_f32.to_le_bytes());
    }
    let p = RoomProfile::from_bytes(&bytes).unwrap();
    // The real room adapter must capture recursive reverb history as well.
    let mut a = RoomRenderer::new(RoomProcessor::new(p, OutputLayout::Stereo, controls()).unwrap());
    run(&mut a, &signal(2, 1237), 127);
    let mut b = a.clone();
    let tail = vec![0.; 3000];
    assert_eq!(run(&mut a, &tail, 37), run(&mut b, &tail, 257));
    for i in [8, 12, 16, 20, 32, 44, HEADER] {
        let mut bad = bytes.clone();
        bad[i..i + 4].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(RoomProfile::from_bytes(&bad).is_err(), "offset {i}");
    }
    assert!(RoomProfile::from_bytes(&bytes[..bytes.len() - 1]).is_err());
    bytes.push(0);
    assert!(RoomProfile::from_bytes(&bytes).is_err());
}
