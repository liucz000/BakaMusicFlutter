use super::*;

fn long_profile() -> RoomProfile {
    let mut p = profile(OutputLayout::Stereo, false);
    p.taps = 1024;
    p.dry.fill(0.);
    p.ir = (0..4 * p.taps)
        .map(|i| ((i * 13 % 41) as f32 - 20.) * 0.0001)
        .collect();
    p
}
fn reverb() -> ReverbProfile {
    let filters = std::array::from_fn(|i| {
        [
            -0.25,
            0.,
            if (3..7).contains(&i) { 0.4 } else { 0.8 },
            0.1,
            0.,
        ]
    });
    ReverbProfile::new(-3., 2., filters, [0.5; 4], [31, 47, 59, 71]).unwrap()
}

#[test]
fn switching_routes_and_shorter_ir_preserves_accumulated_tail_and_capacity() {
    let mut c = controls();
    c.raw[6] = 0;
    for blocks in 1..=5 {
        let original = long_profile();
        let mut p = RoomProcessor::new(original.clone(), OutputLayout::Stereo, c).unwrap();
        let x = signal(2, 256);
        let mut out = [0.; 512];
        for _ in 0..blocks {
            p.process_into(&x, &mut out).unwrap();
        }
        let mut reference = p.clone();
        // Add the virtual center route and shorten the IR while tails are live.
        let mut next = profile(OutputLayout::Stereo, true);
        next.ir.fill(0.);
        next.dry.fill(0.);
        p.set_profile(next).unwrap();
        assert_eq!(p.impulse_frames(), 2);
        let mut expected = [0.; 512];
        let mut nonzero = false;
        for _ in 0..6 {
            p.process_into(&[0.; 512], &mut out).unwrap();
            reference.process_into(&[0.; 512], &mut expected).unwrap();
            assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
            nonzero |= out.iter().any(|&v| v != 0.);
        }
        assert!(nonzero);
        p.set_profile(original.clone()).unwrap();
        assert_eq!(p.impulse_frames(), 1024);
        p.reset();
        p.process_into(&x, &mut out).unwrap();
        RoomProcessor::new(original, OutputLayout::Stereo, c)
            .unwrap()
            .process_into(&x, &mut expected)
            .unwrap();
        assert_eq!(out.map(f32::to_bits), expected.map(f32::to_bits));
    }
}

#[test]
fn repeated_model_keeps_focus_and_iir_history_but_clears_reverb_rings() {
    let mut model = long_profile();
    model.reverb = Some(reverb());
    model.dry.fill(0.2);
    let mut p = RoomProcessor::new(model.clone(), OutputLayout::Stereo, controls()).unwrap();
    let mut out = [0.; 512];
    for _ in 0..8 {
        p.process_into(&signal(2, 256), &mut out).unwrap();
    }
    let focus = [p.focus.x1.to_bits(), p.focus.y1.to_bits()];
    let mut fresh = RoomProcessor::new(model.clone(), OutputLayout::Stereo, controls()).unwrap();
    let mut continued = p.clone();
    p.set_profile(model.clone()).unwrap();
    assert_eq!([p.focus.x1.to_bits(), p.focus.y1.to_bits()], focus);
    let mut reset = [0.; 512];
    let mut unreset = [0.; 512];
    let mut differs_fresh = false;
    let mut differs_continued = false;
    for _ in 0..8 {
        p.process_into(&[0.; 512], &mut out).unwrap();
        fresh.process_into(&[0.; 512], &mut reset).unwrap();
        continued.process_into(&[0.; 512], &mut unreset).unwrap();
        differs_fresh |= out != reset;
        differs_continued |= out != unreset;
    }
    assert!(differs_fresh && differs_continued);
    // Disabling the model's reverb freezes its state; re-enabling has the same
    // history as immediately re-selecting it without processing in between.
    let mut immediate = p.clone();
    immediate.set_profile(model.clone()).unwrap();
    let mut disabled = model.clone();
    disabled.reverb = None;
    p.set_profile(disabled).unwrap();
    let frozen = format!("{:?}", p.reverb);
    p.process_into(&signal(2, 256), &mut out).unwrap();
    assert_eq!(format!("{:?}", p.reverb), frozen);
    p.set_profile(model).unwrap();
    assert_eq!(format!("{:?}", p.reverb), format!("{:?}", immediate.reverb));
}

#[test]
fn model_errors_leave_history_untouched_and_adapter_keeps_pending_pcm() {
    let initial = long_profile();
    let mut p = RoomProcessor::new(initial.clone(), OutputLayout::Stereo, controls()).unwrap();
    let x = signal(2, 256);
    let mut out = [0.; 512];
    p.process_into(&x, &mut out).unwrap();
    let before = format!("{p:?}");
    for kind in 0..3 {
        let mut bad = initial.clone();
        match kind {
            0 => bad.sample_rate = 44100,
            1 => bad.mask = 3,
            _ => bad.taps = 1025,
        }
        assert_eq!(p.set_profile(bad), Err(Error::Profile));
        assert_eq!(format!("{p:?}"), before);
    }
    assert!(
        RoomProcessor::with_capacity(initial.clone(), OutputLayout::Stereo, controls(), 1023)
            .is_err()
    );
    assert!(
        RoomProcessor::with_capacity(
            initial.clone(),
            OutputLayout::Stereo,
            controls(),
            MAX_IR_FRAMES + 1
        )
        .is_err()
    );
    let mut r = RoomRenderer::new(p);
    r.process_into(&x, &mut out).unwrap();
    let pending = r.output;
    r.set_profile(initial.clone()).unwrap();
    r.process_into(&x[..34], &mut out).unwrap();
    assert_eq!(&out[..34], &pending[..34]);
    let before = format!("{r:?}");
    assert_eq!(r.set_profile(initial.clone()), Err(Error::Buffer));
    assert_eq!(format!("{r:?}"), before);
    r.finish();
    assert_eq!(r.set_profile(initial), Err(Error::Finished));
}

#[test]
fn explicit_capacity_allows_longer_models_without_discarding_old_tail() {
    let small = profile(OutputLayout::Stereo, false);
    let mut p =
        RoomProcessor::with_capacity(small, OutputLayout::Stereo, controls(), 1024).unwrap();
    p.process_into(&signal(2, 256), &mut [0.; 512]).unwrap();
    p.set_profile(long_profile()).unwrap();
    let mut cloned = p.clone();
    let mut a = [0.; 512];
    let mut b = a;
    p.process_into(&signal(2, 256), &mut a).unwrap();
    cloned.process_into(&signal(2, 256), &mut b).unwrap();
    assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits));
}
