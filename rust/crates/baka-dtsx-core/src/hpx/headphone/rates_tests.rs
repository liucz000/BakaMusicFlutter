use super::*;
use crate::hpx::{
    aeq::AeqProfile,
    limiter::LimiterProfile,
    mbhl::{MbhlControls, MbhlProfile},
    room::{RoomControls, RoomProfile},
};

fn processor(rate: u32) -> HeadphoneProcessor {
    let mut bytes = Vec::from(*b"BHPXRM01");
    for w in [rate, 6, 2, 0, 0, 0, 0, 1_f32.to_bits(), 0] {
        bytes.extend(w.to_le_bytes());
    }
    bytes.extend(b"BHPRVB01");
    for w in [rate, 0, 10_f32.to_bits(), 200] {
        bytes.extend(w.to_le_bytes());
    }
    for i in 0..9 {
        for v in [
            0_f32,
            0.,
            if (3..7).contains(&i) { 0.5 } else { 1. },
            0.,
            0.,
        ] {
            bytes.extend(v.to_le_bytes());
        }
    }
    for _ in 0..4 {
        bytes.extend(0.2_f32.to_le_bytes());
    }
    for n in [7_u32, 11, 19, 37] {
        bytes.extend(n.to_le_bytes());
    }
    for v in [1_f32, 0., 0., 1., 0., 0., 0., 0., 0., 0., 0., 0.] {
        bytes.extend(v.to_le_bytes());
    }
    let room = RoomProcessor::new(
        RoomProfile::from_bytes(&bytes).unwrap(),
        OutputLayout::Stereo,
        RoomControls::from_q30([
            0,
            1 << 30,
            1 << 30,
            0,
            1,
            1 << 30,
            0,
            0,
            0,
            1 << 30,
            1 << 30,
            1 << 30,
        ])
        .unwrap(),
    )
    .unwrap();
    let eq = AeqProcessor::new(
        AeqProfile::with_sample_rate([vec![], vec![]], [true; 2], [[1.; 4]; 2], false, rate)
            .unwrap(),
    );
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 1;
    raw[5] = 1;
    raw[15] = 1;
    let limiter = LimiterProfile::with_sample_rate(raw, 37, 37, rate).unwrap();
    HeadphoneProcessor::with_mbhl(
        room,
        None,
        eq,
        MbhlProcessor::new(
            MbhlProfile::new(
                MbhlControls {
                    master_bypass: false,
                    enabled: true,
                    three_band: false,
                    output_gain: 1.,
                    bypass_gain: 1.,
                },
                [[0., 0., 1., 0., 0.]; 4],
                std::array::from_fn(|_| limiter.clone()),
            )
            .unwrap(),
        ),
    )
}

#[test]
fn rate_identity_and_mismatches_are_validated_before_buffering_or_output() {
    let p = processor(44100);
    let mf = crate::hpx::upmix::tests::profile(true);
    let mf44 = crate::hpx::upmix::UpmixProfile::with_sample_rate(
        [[-0.8, 0.1, 0.1], [-0.5, -0.75, 0.75], [-0.9, 0.1, 0.]],
        crate::hpx::upmix::UpmixControls {
            front_gain: 0.25,
            surround_gain: 0.7,
            front_retention: 0.25,
            steering_limit: 0.1,
            surround_delay: true,
        },
        44100,
    )
    .unwrap();
    assert!(
        super::tests::processor(OutputLayout::Surround51, 1)
            .with_upmix(crate::hpx::upmix::UpmixProcessor::new(mf44))
            .is_err()
    );
    assert!(
        super::tests::processor(OutputLayout::Stereo, 1)
            .with_upmix(crate::hpx::upmix::UpmixProcessor::new(mf))
            .is_err()
    );
    assert_eq!(p.sample_rate(), 44100);
    let input = super::tests::signal(512, 2);
    let mut output = [19.; 1024];
    let mut reference = p.clone();
    reference.process_into(&input[..512], &mut output).unwrap();
    {
        let mut bad = p.clone();
        bad.aeq = processor(48000).aeq;
        assert_eq!(
            bad.process_into(&input[..512], &mut output),
            Err(Error::Profile)
        );
        let mut renderer = HeadphoneRenderer::new(bad);
        output.fill(19.);
        assert_eq!(
            renderer.process_into(&input[..34], &mut output),
            Err(Error::Profile)
        );
        assert_eq!(output, [19.; 1024]);
        assert_eq!(renderer.position, 0);
    }
    let mut wrong_dynamics = p.clone();
    wrong_dynamics.limiter = processor(48000).limiter;
    assert!(wrong_dynamics.validate_rate().is_err());
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 1;
    raw[5] = 1;
    raw[15] = 1;
    let limiter =
        LimiterProcessor::new(LimiterProfile::with_sample_rate(raw, 37, 37, 44100).unwrap());
    let single = HeadphoneProcessor::new(p.room.clone(), None, p.aeq.clone(), limiter);
    let Dynamics::Single(_, balance) = single.limiter else {
        panic!("wrong dynamics")
    };
    assert_eq!(balance.history_words()[0], 441);
    assert!(crate::hpx::session::HeadphoneSession::new(65536, p.clone()).is_err());
    let mut r = HeadphoneRenderer::new(p.clone());
    assert_eq!(r.sample_rate(), 44100);
    let mut a = Vec::new();
    for x in input.chunks(34) {
        let n = r.process_into(x, &mut output).unwrap();
        a.extend_from_slice(&output[..2 * n]);
    }
    let mut baseline = HeadphoneRenderer::new(p);
    let mut b = [0.; 1024];
    baseline.process_into(&input, &mut b).unwrap();
    assert_eq!(a, b);
}

#[test]
fn device_rate_mismatch_is_rejected_before_history_and_output() {
    use crate::hpx::device::{DeviceControls, DeviceProcessor, DeviceProfile};
    for rate in [44100, 48000] {
        let device = |r| {
            DeviceProcessor::new(
                DeviceProfile::with_sample_rate(
                    std::array::from_fn(|_| vec![[0., 0., 1., 0., 0.]]),
                    [3, 7],
                    r,
                )
                .unwrap(),
                DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30]).unwrap(),
            )
        };
        let mut p = processor(rate);
        p.device = Some(device(rate));
        assert!(p.validate_rate().is_ok());
        let input = super::tests::signal(256, 2);
        let mut output = [19.; 512];
        p.process_into(&input, &mut output).unwrap();
        p.device = Some(device(if rate == 44100 { 48000 } else { 44100 }));
        output.fill(19.);
        assert_eq!(p.process_into(&input, &mut output), Err(Error::Profile));
        assert_eq!(output, [19.; 512]);
        let mut r = HeadphoneRenderer::new(p);
        assert_eq!(
            r.process_into(&input[..34], &mut output),
            Err(Error::Profile)
        );
        assert_eq!(r.position, 0);
        assert_eq!(output, [19.; 512]);
    }
}

#[test]
fn geq_rate_checked_on_attachment_and_before_buffering() {
    use crate::hpx::geq::{GeqControls, GeqProcessor, GeqProfile};
    for rate in [44100, 48000] {
        let geq = |r| {
            GeqProcessor::new(
                GeqProfile::with_sample_rate([0.; 10], [1.; 10], GeqControls::default(), r)
                    .unwrap(),
            )
        };
        let wrong_rate = if rate == 44100 { 48000 } else { 44100 };
        assert!(processor(rate).with_geq(geq(wrong_rate)).is_err());
        let mut p = processor(rate).with_geq(geq(rate)).unwrap();
        assert!(p.clone().with_geq(geq(rate)).is_err());
        let input = super::tests::signal(256, 2);
        let mut output = [19.; 512];
        p.process_into(&input, &mut output).unwrap();
        p.geq = Some(geq(wrong_rate));
        output.fill(19.);
        assert_eq!(p.process_into(&input, &mut output), Err(Error::Profile));
        assert_eq!(output, [19.; 512]);
        let mut renderer = HeadphoneRenderer::new(p);
        assert_eq!(
            renderer.process_into(&input[..34], &mut output),
            Err(Error::Profile)
        );
        assert_eq!(renderer.position, 0);
        assert_eq!(output, [19.; 512]);
        renderer.finish();
        assert_eq!(renderer.drain_into(&mut output), Err(Error::Profile));
        assert_eq!(output, [19.; 512]);
    }
}
