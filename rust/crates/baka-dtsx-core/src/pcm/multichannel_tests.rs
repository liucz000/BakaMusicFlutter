use super::tests::synthetic_layout;
use super::*;

#[test]
fn native_limiting_keeps_quiet_channels_independent_and_clones_all_history() {
    let order = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
    let mut hot = output::NativeOutput::default();
    let mut quiet = output::NativeOutput::default();
    let mut a = [[0.; 1024]; 10];
    let mut b = [[0.; 1024]; 10];
    let mut planes = [[0.0625; 1024]; 10];
    for _ in 0..6 {
        quiet.process(&planes, &order, &mut b);
        planes[0].fill(1.);
        planes[3].fill(-1.); // LFE must not suppress quiet fullband channels.
        hot.process(&planes, &order, &mut a);
        for c in [1, 2, 4, 5, 6, 7, 8, 9] {
            assert_eq!(a[c], b[c]);
        }
        planes[0].fill(0.0625);
        planes[3].fill(0.0625);
    }
    assert!(a[0].iter().all(|&v| v < 1. && v > 0.85));
    let mut restored = hot.clone();
    for _ in 0..4 {
        hot.process(&planes, &order, &mut a);
        restored.process(&planes, &order, &mut b);
        assert_eq!(a, b);
    }
}

#[test]
fn native_speaker_impulses_preserve_lfe_heights_and_sdk_processing_delay() {
    for (layout, heights) in [
        (OutputLayout::Surround51, false),
        (OutputLayout::Surround514, true),
    ] {
        let packet = synthetic_layout(true, heights);
        let mut parser = FrameParser::new();
        let frame = parser.parse(&packet).unwrap();
        let metadata = FullChannelMixMetadata::parse(frame.metadata).unwrap();
        let mut headers = AceFrameParser::new();
        let ace = headers.parse(frame.audio).unwrap();
        let routing = SpeakerRouting::new(&metadata, &ace).unwrap();
        let order = output::native_order(layout, &routing).unwrap();
        // ACE order: LFE, C, L, R, Ls, Rs, Lh, Rh, Lhr, Rhr.
        assert_eq!(
            &order[..layout.channels()],
            &([2, 3, 1, 0, 4, 5, 6, 7, 8, 9])[..layout.channels()]
        );
        assert_eq!(layout.speakers()[3], Speaker::Lfe1);
        assert_eq!(layout.processing_delay_samples(), 288);
        for (destination, &source) in order[..layout.channels()].iter().enumerate() {
            let mut planes = [[0.; 1024]; 10];
            planes[source][0] = 0.125;
            planes[source][1023] = -0.0625;
            let mut pcm = [[19.; 1024]; 10];
            let mut processor = output::NativeOutput::default();
            processor.process(&planes, &order[..layout.channels()], &mut pcm);
            for (channel, values) in pcm.iter().enumerate() {
                for (i, sample) in values.iter().enumerate() {
                    assert_eq!(
                        sample.to_bits(),
                        if channel == destination && i == 288 {
                            0.125_f32.to_bits()
                        } else {
                            0
                        }
                    );
                }
            }
            processor.process(&[[0.; 1024]; 10], &order[..layout.channels()], &mut pcm);
            assert_eq!(pcm[destination][287], -0.0625);
            pcm[destination][287] = 0.;
            assert!(pcm.as_flattened().iter().all(|&x| x == 0.));
        }
    }
}

#[test]
fn native_decode_reset_checkpoint_and_buffer_contracts() {
    for (layout, heights) in [
        (OutputLayout::Surround51, false),
        (OutputLayout::Surround514, true),
    ] {
        let mut decoder = Box::new(PcmDecoder::with_output_layout(layout));
        let sync = synthetic_layout(true, heights);
        let mut legacy = [[9.; 1024]; 2];
        assert_eq!(
            decoder.decode_into(&sync, &mut legacy),
            Err(PcmError::OutputBuffer)
        );
        assert_eq!(legacy, [[9.; 1024]; 2]);
        assert!(!decoder.needs_reset());
        let mut pcm = [[19.; 1024]; 10];
        let first = decoder.decode_planar_into(&sync, &mut pcm).unwrap();
        assert_eq!((first.index, first.output_layout), (0, layout));
        assert!(pcm.as_flattened().iter().all(|x| x.is_finite()));
        // This fixture's raw LFE noise is below one output Q23 unit. Explicit
        // nonzero LFE impulses and hot levels are covered by the processor tests.
        assert!(
            pcm.iter()
                .enumerate()
                .filter(|(c, _)| *c != 3)
                .all(|(_, plane)| plane.iter().all(|&x| x == 0.))
        );
        assert!(decoder.mixer.is_none());
        let checkpoint = decoder.checkpoint().unwrap();
        let next = synthetic_layout(false, heights);
        let expected = decoder.decode_planar_into(&next, &mut pcm).unwrap();
        let expected_pcm = pcm;
        decoder.restore(&checkpoint);
        assert_eq!(
            decoder.decode_planar_into(&next, &mut pcm).unwrap(),
            expected
        );
        assert_eq!(pcm, expected_pcm);
        decoder.reset();
        assert_eq!(decoder.output_layout(), layout);
        assert_eq!(
            decoder.decode_planar_into(&sync, &mut pcm).unwrap().index,
            0
        );
        let sentinel = [[19.; 1024]; 10];
        pcm = sentinel;
        assert_eq!(
            decoder.decode_planar_into(&synthetic_layout(true, !heights), &mut pcm),
            Err(PcmError::ConfigurationChanged)
        );
        assert_eq!(pcm, sentinel);
        assert!(decoder.needs_reset());
        decoder.reset();
        assert_eq!(
            decoder.decode_planar_into(&synthetic_layout(true, !heights), &mut pcm),
            Err(PcmError::UnsupportedConfiguration)
        );
        assert_eq!(pcm, sentinel);
    }
}

#[test]
fn stereo_planar_api_matches_legacy_and_clears_unused_planes() {
    let mut legacy = Box::new(PcmDecoder::new());
    let mut planar = Box::new(PcmDecoder::new());
    for i in 0..4 {
        let packet = synthetic_layout(i == 0, true);
        let mut a = [[0.; 1024]; 2];
        let mut b = [[19.; 1024]; 10];
        assert_eq!(
            legacy.decode_into(&packet, &mut a),
            planar.decode_planar_into(&packet, &mut b)
        );
        assert_eq!(&b[..2], &a);
        assert!(b[2..].as_flattened().iter().all(|&v| v == 0.));
    }
}
