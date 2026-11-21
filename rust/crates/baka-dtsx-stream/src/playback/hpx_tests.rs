use super::*;
use baka_dtsx_core::{
    ReadResult,
    hpx::{
        aeq::{AeqProcessor, AeqProfile},
        device::{DeviceControls, DeviceProcessor, DeviceProfile},
        headphone::{
            HeadphoneProcessor,
            spatial::{SpatialMode, SpatialPreset, SpatialProfiles},
        },
        limiter::LimiterProfile,
        mbhl::{MbhlControls, MbhlProcessor, MbhlProfile},
        room::{RoomControls, RoomProcessor, RoomProfile},
        session::{Control as HpxControl, ControlEvent, HeadphoneSession},
    },
};

// Synthetic, caller-owned coefficients. No SDK model or reference PCM is used.
fn model(layout: OutputLayout, gain: f32) -> SpatialProcessor {
    let mask = if layout == OutputLayout::Surround514 {
        0x0180_a03f
    } else {
        0x3f
    };
    let mut room = b"BHPXRM01".to_vec();
    let append = |bytes: &mut Vec<u8>, words: &[u32]| {
        bytes.extend(words.iter().flat_map(|w| w.to_le_bytes()));
    };
    append(&mut room, &[48000, mask, 2, 0]);
    append(&mut room, &[0.; 5].map(f32::to_bits));
    room.extend(b"BHPRVB01");
    append(
        &mut room,
        &[48000, (-3_f32).to_bits(), 2_f32.to_bits(), 400],
    );
    for i in 0..9 {
        let b0: f32 = if (3..7).contains(&i) { 0.5 } else { 1. };
        append(&mut room, &[0., 0., b0, 0., 0.].map(f32::to_bits));
    }
    append(&mut room, &[0.5_f32.to_bits(); 4]);
    append(&mut room, &[31, 47, 59, 71]);
    append(&mut room, &vec![0.1_f32.to_bits(); layout.channels() * 6]);
    let profile = RoomProfile::from_bytes(&room).unwrap();
    let controls =
        RoomControls::from_q30([0, 1 << 30, 1 << 30, 0, 1, 1 << 30, 0, 0, 0, 0, 0, 0]).unwrap();
    let aeq = AeqProfile::new([vec![], vec![]], [true; 2], [[1.; 4]; 2], false).unwrap();
    let mut raw = [1_f32.to_bits(); 17];
    raw[0] = 0;
    raw[5] = 1;
    raw[15] = 0;
    let mbhl = MbhlProfile::new(
        MbhlControls {
            master_bypass: false,
            enabled: true,
            three_band: false,
            output_gain: gain,
            bypass_gain: 1.,
        },
        [[0., 0., 1., 0., 0.]; 4],
        std::array::from_fn(|_| LimiterProfile::new(raw, 37).unwrap()),
    )
    .unwrap();
    let device = DeviceProcessor::new(
        DeviceProfile::new([vec![], vec![]], [3, 7]).unwrap(),
        DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 30, 1 << 30]).unwrap(),
    );
    let processor = HeadphoneProcessor::with_mbhl(
        RoomProcessor::new(profile.clone(), layout, controls).unwrap(),
        Some(device),
        AeqProcessor::new(aeq.clone()),
        MbhlProcessor::new(mbhl.clone()),
    );
    let profiles = SpatialProfiles::default_only(
        vec![profile],
        SpatialPreset {
            room_index: 0,
            room_controls: controls,
            aeq,
            mbhl,
        },
    )
    .unwrap();
    SpatialProcessor::new(processor, profiles, SpatialMode::Default).unwrap()
}

fn input(layout: OutputLayout) -> Vec<u8> {
    fixture::mp4_layout(8, Some((17, 6000)), 1, layout == OutputLayout::Surround514).0
}
fn factory(bytes: &[u8]) -> SourceFactory {
    let bytes = bytes.to_vec();
    Box::new(move |_| {
        Ok(OpenedSource::new(
            Cursor::new(bytes.clone()),
            SourceIdentity::new(&[1])?,
        ))
    })
}
fn reference(bytes: &[u8], processor: SpatialProcessor, events: &[ControlEvent]) -> Vec<f32> {
    use baka_dtsx_container::{Mp4Index, PcmTimeline};
    let mut source = Cursor::new(bytes);
    let index = Mp4Index::read(&mut source, Default::default()).unwrap();
    let timeline = PcmTimeline::from_index(&index).unwrap();
    let mut session = HeadphoneSession::with_spatial(index.max_sample_bytes(), processor).unwrap();
    session.append_control_events(events).unwrap();
    let mut input = vec![0; index.max_sample_bytes()];
    let mut output = [0.; 2048];
    let mut result = Vec::new();
    for packet in 0..index.samples().len() {
        let n = index.read_sample(&mut source, packet, &mut input).unwrap();
        assert_eq!(session.push(&input[..n]).unwrap().consumed, n);
        let ReadResult::Samples(chunk) = session.read_into(&mut output).unwrap() else {
            panic!("missing PCM")
        };
        if let Some(span) = timeline.present(chunk.first_sample, chunk.frames).unwrap() {
            result.extend_from_slice(
                &output[span.source_offset * 2..(span.source_offset + span.frames) * 2],
            );
        }
    }
    session.finish().unwrap();
    assert!(result.iter().any(|v| *v != 0.));
    result
}
#[derive(Default)]
struct Record {
    generation: u64,
    expected: u64,
    next: u64,
    wanted: usize,
    pcm: Vec<f32>,
    paused: bool,
    pending_reset: bool,
}
impl Sink for Record {
    type Error = ();
    fn reset(&mut self, generation: u64) -> Result<(), ()> {
        self.generation = generation;
        Ok(())
    }
    fn poll_reset(&mut self, generation: u64) -> Result<bool, ()> {
        if self.pending_reset {
            return Ok(false);
        }
        self.reset(generation)?;
        Ok(true)
    }
    fn set_paused(&mut self, paused: bool) -> Result<(), ()> {
        self.paused = paused;
        Ok(())
    }
    fn write(&mut self, first: u64, pcm: &[f32]) -> Result<usize, ()> {
        assert!(!self.paused);
        assert_eq!((self.generation, first), (self.expected, self.next));
        let n = (self.wanted - self.pcm.len() / 2)
            .min(127)
            .min(pcm.len() / 2);
        self.pcm.extend_from_slice(&pcm[..n * 2]);
        self.next += n as u64;
        Ok(n)
    }
}
fn capture(player: &mut Playback, sink: &mut Record, target: u64, expected: &[f32]) {
    let c = player.control();
    c.set_paused(true).unwrap();
    ready(&c);
    sink.expected = c.snapshot().generation;
    sink.next = target;
    sink.pcm.clear();
    sink.wanted = (expected.len() / 2 - target as usize).min(2049);
    assert_eq!(player.output().pump(sink), Delivery::Paused);
    c.set_paused(false).unwrap();
    wait(|| {
        assert!(!matches!(player.output().pump(sink), Delivery::Failed(_)));
        sink.pcm.len() == sink.wanted * 2
    });
    c.set_paused(true).unwrap();
    assert_eq!(player.output().pump(sink), Delivery::Paused);
    wait(|| !c.snapshot().busy);
    assert_eq!(
        sink.pcm.iter().map(|v| v.to_bits()).collect::<Vec<_>>(),
        expected[target as usize * 2..target as usize * 2 + sink.pcm.len()]
            .iter()
            .map(|v| v.to_bits())
            .collect::<Vec<_>>()
    );
}

#[test]
fn replacement_resets_warm_model_clears_automation_and_survives_seek_select_stop() {
    for layout in [OutputLayout::Surround51, OutputLayout::Surround514] {
        let bytes = input(layout);
        let original = model(layout, 1.);
        let mut next = model(layout, 0.25);
        let expected = reference(&bytes, next.clone(), &[]);
        let old = reference(&bytes, original.clone(), &[]);
        assert_ne!(old, expected);
        next.process_into(&vec![0.375; 1024 * layout.channels()], &mut [0.; 2048])
            .unwrap();
        let mut player = Playback::with_hpx(Options::default(), original).unwrap();
        let c = player.control();
        c.select(factory(&bytes), 0).unwrap();
        ready(&c);
        c.set_hpx_controls(
            c.snapshot().generation,
            0,
            &[ControlEvent {
                sample_frame: 0,
                control: HpxControl::DeviceControls(
                    DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 29, 1 << 30]).unwrap(),
                ),
            }],
        )
        .unwrap();
        ready(&c);
        c.replace_hpx_model(c.snapshot().generation, 13, next)
            .unwrap();
        let mut sink = Record::default();
        capture(&mut player, &mut sink, 13, &expected);
        for target in [1024, 1, 0, expected.len() as u64 / 2] {
            c.seek(target).unwrap();
            capture(&mut player, &mut sink, target, &expected);
        }
        c.stop().unwrap();
        c.select(factory(&bytes), 0).unwrap();
        capture(&mut player, &mut sink, 0, &expected);
        assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
    }
}

#[test]
fn replacement_rejections_preserve_model_queue_and_generation() {
    let layout = OutputLayout::Surround51;
    let bytes = input(layout);
    let original = model(layout, 1.);
    let expected = reference(&bytes, original.clone(), &[]);
    let mut player = Playback::with_hpx(Options::default(), original).unwrap();
    let c = player.control();
    assert_eq!(
        c.replace_hpx_model(0, 0, model(layout, 0.5)),
        Err(ControlError::NoSource)
    );
    c.select(factory(&bytes), 0).unwrap();
    ready(&c);
    c.set_paused(false).unwrap();
    full(&c);
    c.set_paused(true).unwrap();
    let before = format!("{:?}", c.snapshot());
    let generation = c.snapshot().generation;
    for (g, target, candidate, error) in [
        (
            generation - 1,
            0,
            model(layout, 0.5),
            ControlError::StaleGeneration,
        ),
        (
            generation,
            c.snapshot().sample_frames.unwrap() + 1,
            model(layout, 0.5),
            ControlError::InvalidTarget,
        ),
        (
            generation,
            0,
            model(OutputLayout::Surround514, 0.5),
            ControlError::InvalidModel,
        ),
    ] {
        assert_eq!(c.replace_hpx_model(g, target, candidate), Err(error));
        assert_eq!(format!("{:?}", c.snapshot()), before);
    }
    let mut sink = Record::default();
    capture(&mut player, &mut sink, 0, &expected);
    assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
    assert_eq!(
        c.replace_hpx_model(generation, 0, model(layout, 0.5)),
        Err(ControlError::Closed)
    );
    let player = Playback::new(Options::default()).unwrap();
    assert_eq!(
        player.control().replace_hpx_model(0, 0, model(layout, 0.5)),
        Err(ControlError::HpxUnavailable)
    );
}

#[test]
fn coalesced_models_and_controls_require_latest_sink_reset_and_new_model_reference() {
    let layout = OutputLayout::Surround51;
    let bytes = input(layout);
    let next = model(layout, 0.25);
    let events = [ControlEvent {
        sample_frame: 0,
        control: HpxControl::DeviceControls(
            DeviceControls::from_q30([0, 1, 0, 1 << 30, 1 << 29, 1 << 30]).unwrap(),
        ),
    }];
    let expected = reference(&bytes, next.clone(), &events);
    let mut player = Playback::with_hpx(Options::default(), model(layout, 1.)).unwrap();
    let c = player.control();
    c.select(factory(&bytes), 0).unwrap();
    ready(&c);
    let mut sink = Record {
        pending_reset: true,
        ..Default::default()
    };
    c.replace_hpx_model(c.snapshot().generation, 1024, model(layout, 0.5))
        .unwrap();
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    c.replace_hpx_model(c.snapshot().generation, 0, next)
        .unwrap();
    c.set_hpx_controls(c.snapshot().generation, 0, &events)
        .unwrap();
    for target in [1, 1024, 13] {
        c.seek(target).unwrap();
    }
    c.set_paused(false).unwrap();
    full(&c);
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    assert!(sink.pcm.is_empty());
    sink.pending_reset = false;
    capture(&mut player, &mut sink, 13, &expected);
    assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
}

#[test]
fn model_rebuild_rejects_changed_source_entity() {
    let bytes = input(OutputLayout::Surround51);
    let mut opens = 0;
    let source: SourceFactory = Box::new(move |_| {
        opens += 1;
        Ok(OpenedSource::new(
            Cursor::new(bytes.clone()),
            SourceIdentity::new(&[opens])?,
        ))
    });
    let mut player =
        Playback::with_hpx(Options::default(), model(OutputLayout::Surround51, 1.)).unwrap();
    let c = player.control();
    c.select(source, 0).unwrap();
    ready(&c);
    c.replace_hpx_model(
        c.snapshot().generation,
        0,
        model(OutputLayout::Surround51, 0.5),
    )
    .unwrap();
    wait(|| c.snapshot().failure.is_some());
    assert_eq!(c.snapshot().failure, Some(Failure::SourceChanged));
    assert_eq!(c.snapshot().buffered_packets, 0);
    assert_eq!(player.shutdown(&mut Record::default()), Delivery::Closed);
}

#[test]
fn model_preparation_requires_source_bounds_and_generation_capacity() {
    let layout = OutputLayout::Surround51;
    let bytes = input(layout);
    let release = Arc::new(AtomicBool::new(false));
    let gate = release.clone();
    let (started, receiver) = mpsc::channel();
    let factory: SourceFactory = Box::new(move |token| {
        started.send(()).unwrap();
        while !gate.load(Ordering::SeqCst) && !token.is_cancelled() {
            thread::sleep(Duration::from_millis(1));
        }
        Ok(OpenedSource::new(
            Cursor::new(bytes.clone()),
            SourceIdentity::new(&[1])?,
        ))
    });
    let mut player = Playback::with_hpx(Options::default(), model(layout, 1.)).unwrap();
    let c = player.control();
    let generation = c.select(factory, 0).unwrap();
    receiver.recv_timeout(Duration::from_secs(5)).unwrap();
    let before = format!("{:?}", c.snapshot());
    assert_eq!(
        c.replace_hpx_model(generation, 0, model(layout, 0.5)),
        Err(ControlError::NotPrepared)
    );
    assert_eq!(format!("{:?}", c.snapshot()), before);
    release.store(true, Ordering::SeqCst);
    ready(&c);
    c.0.lock().snapshot.generation = u64::MAX;
    let before = format!("{:?}", c.snapshot());
    assert_eq!(
        c.replace_hpx_model(u64::MAX, 0, model(layout, 0.5)),
        Err(ControlError::GenerationExhausted)
    );
    assert_eq!(format!("{:?}", c.snapshot()), before);
    assert_eq!(player.shutdown(&mut Record::default()), Delivery::Closed);
}
