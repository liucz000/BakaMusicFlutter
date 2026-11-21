use super::*;
#[path = "hpx_tests.rs"]
mod hpx;
use crate::fixture;
use std::{
    cell::Cell,
    io::{self, Cursor, SeekFrom},
    rc::Rc,
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        mpsc,
    },
    time::{Duration, Instant},
};

fn wait(mut condition: impl FnMut() -> bool) {
    let clock = Instant::now();
    while !condition() {
        assert!(
            clock.elapsed() < Duration::from_secs(5),
            "playback deadline"
        );
        thread::sleep(Duration::from_millis(1));
    }
}
fn source(count: u32, identity: u8, opens: Arc<AtomicUsize>) -> SourceFactory {
    Box::new(move |_| {
        opens.fetch_add(1, Ordering::SeqCst);
        // This reader deliberately cannot cross threads.
        struct Local {
            bytes: Cursor<Vec<u8>>,
            reads: Rc<Cell<usize>>,
        }
        impl Read for Local {
            fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
                self.reads.set(self.reads.get() + 1);
                self.bytes.read(out)
            }
        }
        impl Seek for Local {
            fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
                self.bytes.seek(pos)
            }
        }
        Ok(OpenedSource::new(
            Local {
                bytes: Cursor::new(fixture::mp4(count, None).0),
                reads: Rc::new(Cell::new(0)),
            },
            SourceIdentity::new(&[identity])?,
        ))
    })
}
#[derive(Default)]
struct Recording {
    generation: u64,
    resets: Vec<u64>,
    positions: Vec<(u64, u64, usize)>,
    limit: Option<usize>,
    paused: bool,
}
impl Sink for Recording {
    type Error = ();
    fn reset(&mut self, generation: u64) -> Result<(), ()> {
        self.generation = generation;
        self.resets.push(generation);
        Ok(())
    }
    fn set_paused(&mut self, paused: bool) -> Result<(), ()> {
        self.paused = paused;
        Ok(())
    }
    fn write(&mut self, first: u64, pcm: &[f32]) -> Result<usize, ()> {
        assert!(!self.paused);
        assert!(!pcm.is_empty() && pcm.len().is_multiple_of(2));
        assert!(pcm.iter().all(|&s| s == 0.));
        let n = self.limit.unwrap_or(1024).min(pcm.len() / 2);
        if n > 0 {
            self.positions.push((self.generation, first, n));
        }
        Ok(n)
    }
}
fn ready(control: &Control) {
    wait(|| {
        let s = control.snapshot();
        s.prepared.is_some() && !s.busy
    });
}
#[test]
fn ordinary_playback_rejects_hpx_without_invalidating_queued_pcm() {
    let player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    let generation = c
        .select(source(8, 1, Arc::new(AtomicUsize::new(0))), 0)
        .unwrap();
    ready(&c);
    c.set_paused(false).unwrap();
    full(&c);
    c.set_paused(true).unwrap();
    let before = format!("{:?}", c.snapshot());
    assert_eq!(
        c.set_hpx_controls(generation, 0, &[]),
        Err(ControlError::HpxUnavailable)
    );
    assert_eq!(format!("{:?}", c.snapshot()), before);
}
fn full(control: &Control) {
    wait(|| {
        let s = control.snapshot();
        s.buffered_packets == 2 && !s.busy
    });
}

#[test]
fn native_sink_negotiation_partial_writes_seek_and_eof() {
    struct NativeSink {
        layout: OutputLayout,
        configurations: usize,
        next: u64,
    }
    impl Sink for NativeSink {
        type Error = ();
        fn reset(&mut self, _: u64) -> Result<(), ()> {
            Ok(())
        }
        fn set_paused(&mut self, _: bool) -> Result<(), ()> {
            Ok(())
        }
        fn configure(&mut self, layout: OutputLayout, rate: u32) -> Result<bool, ()> {
            assert_eq!((layout, rate), (self.layout, 48000));
            self.configurations += 1;
            Ok(true)
        }
        fn write(&mut self, first: u64, pcm: &[f32]) -> Result<usize, ()> {
            assert!(self.configurations > 0);
            assert_eq!(first, self.next);
            let channels = self.layout.channels();
            assert!(pcm.len().is_multiple_of(channels));
            for frame in pcm.chunks_exact(channels) {
                assert!(frame[3].is_finite());
                assert!(frame.iter().enumerate().all(|(c, &v)| c == 3 || v == 0.));
            }
            let frames = (pcm.len() / channels).min(7);
            self.next += frames as u64;
            Ok(frames)
        }
    }
    for (layout, heights) in [
        (OutputLayout::Surround51, false),
        (OutputLayout::Surround514, true),
    ] {
        let options = Options {
            stream: StreamOptions {
                output_layout: layout,
                ..Default::default()
            },
            ..Default::default()
        };
        let factory = || -> SourceFactory {
            Box::new(move |_| {
                Ok(OpenedSource::new(
                    Cursor::new(fixture::mp4_layout(4, None, 1, heights).0),
                    SourceIdentity::new(&[1])?,
                ))
            })
        };
        // An old sink is rejected before its stereo write callback is invoked.
        let mut player = Playback::new(options).unwrap();
        let control = player.control();
        control.select(factory(), 0).unwrap();
        ready(&control);
        control.set_paused(false).unwrap();
        full(&control);
        let mut old_sink = Recording::default();
        assert_eq!(
            player.output().pump(&mut old_sink),
            Delivery::Failed(Failure::Sink)
        );
        assert!(old_sink.positions.is_empty());
        player.shutdown(&mut old_sink);

        let mut player = Playback::new(options).unwrap();
        let control = player.control();
        control.select(factory(), 0).unwrap();
        ready(&control);
        control.set_paused(false).unwrap();
        full(&control);
        let mut sink = NativeSink {
            layout,
            configurations: 0,
            next: 0,
        };
        assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
        assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
        control.set_paused(true).unwrap();
        control.seek(1033).unwrap();
        assert_eq!(player.output().pump(&mut sink), Delivery::Paused);
        sink.next = 1033;
        ready(&control);
        control.set_paused(false).unwrap();
        let mut end = false;
        wait(|| {
            match player.output().pump(&mut sink) {
                Delivery::End => end = true,
                Delivery::Idle | Delivery::Samples(_) => (),
                other => panic!("unexpected native delivery {other:?}"),
            }
            end
        });
        assert_eq!(sink.next, 4096);
        assert_eq!(sink.configurations, 2);
        assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
    }
}

#[test]
fn pause_backpressure_partial_writes_and_idle_seek_preserve_source() {
    let opens = Arc::new(AtomicUsize::new(0));
    let mut player = Playback::new(Options::default()).unwrap();
    let control = player.control();
    let epoch = control.select(source(640, 1, opens.clone()), 0).unwrap();
    ready(&control);
    assert_eq!(control.snapshot().buffered_packets, 0);
    let mut sink = Recording {
        limit: Some(7),
        ..Recording::default()
    };
    assert_eq!(player.output().pump(&mut sink), Delivery::Paused);
    control.set_paused(false).unwrap();
    full(&control);
    assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
    assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
    assert_eq!(sink.positions, [(epoch, 0, 7), (epoch, 7, 7)]);
    control.set_paused(true).unwrap();
    assert_eq!(player.output().pump(&mut sink), Delivery::Paused);
    assert_eq!(control.snapshot().buffered_packets, 2);
    let next = control.seek(500 * 1024 + 713).unwrap();
    // Flush happens even while the new seek is still preparing and paused.
    assert_eq!(player.output().pump(&mut sink), Delivery::Paused);
    assert_eq!(sink.resets.last(), Some(&next));
    ready(&control);
    assert_eq!(opens.load(Ordering::SeqCst), 1);
    assert!(
        control
            .snapshot()
            .prepared
            .unwrap()
            .stats
            .reconstructed_packets
            > 0
    );
    control.set_paused(false).unwrap();
    full(&control);
    assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
    assert_eq!(sink.positions.last(), Some(&(next, 500 * 1024 + 713, 7)));
    assert_eq!(control.snapshot().maximum_buffered_packets, 2);
}

fn blocked_factory(
    opens: Arc<AtomicUsize>,
    entered: mpsc::Sender<()>,
    release: Arc<AtomicBool>,
) -> SourceFactory {
    let mut normal = source(640, 1, Arc::new(AtomicUsize::new(0)));
    Box::new(move |token| {
        if opens.fetch_add(1, Ordering::SeqCst) == 0 {
            entered.send(()).unwrap();
            wait(|| token.is_cancelled() && release.load(Ordering::SeqCst));
            return Err(Failure::Open);
        }
        normal(token)
    })
}
#[test]
fn twenty_pending_seeks_coalesce_without_losing_selected_source() {
    let opens = Arc::new(AtomicUsize::new(0));
    let (tx, rx) = mpsc::channel();
    let release = Arc::new(AtomicBool::new(false));
    let mut player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    c.select(blocked_factory(opens.clone(), tx, release.clone()), 0)
        .unwrap();
    rx.recv_timeout(Duration::from_secs(5)).unwrap();
    let mut final_epoch = 0;
    for n in 0..20 {
        final_epoch = c.seek(500 * 1024 + n).unwrap();
    }
    assert_eq!(c.snapshot().pending_commands, 1);
    release.store(true, Ordering::SeqCst);
    ready(&c);
    assert_eq!(opens.load(Ordering::SeqCst), 2);
    assert_eq!(
        c.snapshot().prepared.unwrap().plan.presentation_sample,
        500 * 1024 + 19
    );
    c.set_paused(false).unwrap();
    full(&c);
    let mut sink = Recording::default();
    assert!(matches!(
        player.output().pump(&mut sink),
        Delivery::Samples(_)
    ));
    assert_eq!(sink.positions[0].0, final_epoch);
    assert_eq!(sink.positions[0].1, 500 * 1024 + 19);
}
#[test]
fn twenty_source_replacements_drop_obsolete_factories_and_old_errors() {
    let (tx, rx) = mpsc::channel();
    let release = Arc::new(AtomicBool::new(false));
    let player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    c.select(
        blocked_factory(Arc::new(AtomicUsize::new(0)), tx, release.clone()),
        0,
    )
    .unwrap();
    rx.recv_timeout(Duration::from_secs(5)).unwrap();
    let opens = Arc::new(AtomicUsize::new(0));
    for n in 1..=20 {
        c.select(source(640, n, opens.clone()), u64::from(n))
            .unwrap();
    }
    assert_eq!(c.snapshot().pending_commands, 1);
    release.store(true, Ordering::SeqCst);
    ready(&c);
    assert_eq!(opens.load(Ordering::SeqCst), 1);
    assert_eq!(c.snapshot().prepared.unwrap().plan.presentation_sample, 20);
    assert_eq!(c.snapshot().failure, None);
}

#[test]
fn invalid_target_keeps_pcm_and_stop_flushes_without_autoplay() {
    let mut player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    assert_eq!(c.seek(0), Err(ControlError::NoSource));
    let epoch = c
        .select(source(8, 1, Arc::new(AtomicUsize::new(0))), 0)
        .unwrap();
    ready(&c);
    c.set_paused(false).unwrap();
    full(&c);
    assert_eq!(c.seek(8193), Err(ControlError::InvalidTarget));
    assert_eq!(c.snapshot().generation, epoch);
    assert_eq!(c.snapshot().buffered_packets, 2);
    let end = c.seek(8192).unwrap();
    ready(&c);
    wait(|| c.snapshot().ended);
    let mut sink = Recording::default();
    assert_eq!(player.output().pump(&mut sink), Delivery::End);
    assert_eq!(sink.resets, [end]);
    let stopped = c.stop().unwrap();
    assert_eq!(player.output().pump(&mut sink), Delivery::Paused);
    assert_eq!(sink.resets, [end, stopped]);
    assert_eq!(c.seek(0), Err(ControlError::NoSource));
    assert!(sink.positions.is_empty());
}

#[test]
fn publication_and_epoch_change_share_one_serialization_boundary() {
    let mut player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    let old = c
        .select(source(640, 1, Arc::new(AtomicUsize::new(0))), 0)
        .unwrap();
    ready(&c);
    c.set_paused(false).unwrap();
    full(&c);
    let (entered_tx, entered_rx) = mpsc::channel();
    let (release_tx, release_rx) = mpsc::channel();
    struct Blocking {
        log: Recording,
        entered: mpsc::Sender<()>,
        release: mpsc::Receiver<()>,
    }
    impl Sink for Blocking {
        type Error = ();
        fn reset(&mut self, e: u64) -> Result<(), ()> {
            self.log.reset(e)
        }
        fn set_paused(&mut self, p: bool) -> Result<(), ()> {
            self.log.set_paused(p)
        }
        fn write(&mut self, first: u64, pcm: &[f32]) -> Result<usize, ()> {
            self.entered.send(()).unwrap();
            self.release.recv_timeout(Duration::from_secs(5)).unwrap();
            self.log.write(first, pcm)
        }
    }
    let pump = thread::spawn(move || {
        let mut sink = Blocking {
            log: Recording::default(),
            entered: entered_tx,
            release: release_rx,
        };
        player.output().pump(&mut sink);
        (player, sink.log)
    });
    entered_rx.recv_timeout(Duration::from_secs(5)).unwrap();
    let (done_tx, done_rx) = mpsc::channel();
    let control = c.clone();
    let seek = thread::spawn(move || {
        done_tx.send(control.seek(512 * 1024 + 1)).unwrap();
    });
    assert!(matches!(
        done_rx.recv_timeout(Duration::from_millis(20)),
        Err(mpsc::RecvTimeoutError::Timeout)
    ));
    release_tx.send(()).unwrap();
    let next = done_rx
        .recv_timeout(Duration::from_secs(5))
        .unwrap()
        .unwrap();
    seek.join().unwrap();
    let (mut player, mut sink) = pump.join().unwrap();
    assert_eq!(sink.positions[0].0, old);
    ready(&c);
    full(&c);
    player.output().pump(&mut sink);
    assert_eq!(sink.positions.last().unwrap().0, next);
    assert_eq!(sink.resets, [old, next]);
}

#[test]
fn interrupted_reader_reopen_rejects_different_entity_before_decoding() {
    let block = Arc::new(AtomicBool::new(false));
    let opens = Arc::new(AtomicUsize::new(0));
    let (tx, rx) = mpsc::channel();
    struct Interrupt {
        bytes: Cursor<Vec<u8>>,
        block: Arc<AtomicBool>,
        token: Cancellation,
        entered: mpsc::Sender<()>,
    }
    impl Read for Interrupt {
        fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
            if self.block.load(Ordering::SeqCst) {
                self.entered.send(()).unwrap();
                wait(|| self.token.is_cancelled());
                return Err(io::Error::other("cancelled"));
            }
            self.bytes.read(out)
        }
    }
    impl Seek for Interrupt {
        fn seek(&mut self, p: SeekFrom) -> io::Result<u64> {
            self.bytes.seek(p)
        }
    }
    let gate = block.clone();
    let calls = opens.clone();
    let player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    c.select(
        Box::new(move |token| {
            let n = calls.fetch_add(1, Ordering::SeqCst) as u8;
            Ok(OpenedSource::new(
                Interrupt {
                    bytes: Cursor::new(fixture::mp4(640, None).0),
                    block: gate.clone(),
                    token,
                    entered: tx.clone(),
                },
                SourceIdentity::new(&[n])?,
            ))
        }),
        0,
    )
    .unwrap();
    ready(&c);
    block.store(true, Ordering::SeqCst);
    c.seek(500 * 1024).unwrap();
    rx.recv_timeout(Duration::from_secs(5)).unwrap();
    c.seek(600 * 1024).unwrap();
    wait(|| c.snapshot().failure.is_some());
    assert_eq!(c.snapshot().failure, Some(Failure::SourceChanged));
    assert_eq!(c.snapshot().buffered_packets, 0);
    assert_eq!(opens.load(Ordering::SeqCst), 2);
}

#[test]
fn drop_cancels_and_joins_blocked_open_and_closes_remaining_controls() {
    let (tx, rx) = mpsc::channel();
    let exited = Arc::new(AtomicBool::new(false));
    let done = exited.clone();
    let player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    c.select(
        Box::new(move |token| {
            tx.send(()).unwrap();
            wait(|| token.is_cancelled());
            done.store(true, Ordering::SeqCst);
            Err(Failure::Open)
        }),
        0,
    )
    .unwrap();
    rx.recv_timeout(Duration::from_secs(5)).unwrap();
    let clock = Instant::now();
    drop(player);
    assert!(clock.elapsed() < Duration::from_millis(250));
    assert!(exited.load(Ordering::SeqCst));
    assert_eq!(c.seek(0), Err(ControlError::Closed));
}
#[test]
fn source_failure_has_no_automatic_retry_and_panics_fail_closed() {
    let player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    let opens = Arc::new(AtomicUsize::new(0));
    let calls = opens.clone();
    c.select(
        Box::new(move |_| {
            calls.fetch_add(1, Ordering::SeqCst);
            Err(Failure::Open)
        }),
        0,
    )
    .unwrap();
    wait(|| c.snapshot().failure.is_some());
    assert_eq!(c.snapshot().failure, Some(Failure::Open));
    assert_eq!(opens.load(Ordering::SeqCst), 1);
    c.select(Box::new(|_| panic!("test factory panic")), 0)
        .unwrap();
    wait(|| c.snapshot().closed);
    assert_eq!(c.snapshot().failure, Some(Failure::WorkerPanicked));
}
#[test]
fn sink_overreport_clears_queue_and_failure_is_flushed() {
    let mut player = Playback::new(Options::default()).unwrap();
    let c = player.control();
    c.select(source(640, 1, Arc::new(AtomicUsize::new(0))), 0)
        .unwrap();
    ready(&c);
    c.set_paused(false).unwrap();
    full(&c);
    struct Bad {
        resets: usize,
    }
    impl Sink for Bad {
        type Error = ();
        fn reset(&mut self, _: u64) -> Result<(), ()> {
            self.resets += 1;
            Ok(())
        }
        fn set_paused(&mut self, _: bool) -> Result<(), ()> {
            Ok(())
        }
        fn write(&mut self, _: u64, pcm: &[f32]) -> Result<usize, ()> {
            Ok(pcm.len())
        }
    }
    let mut bad = Bad { resets: 0 };
    assert_eq!(
        player.output().pump(&mut bad),
        Delivery::Failed(Failure::Sink)
    );
    assert_eq!(
        player.output().pump(&mut bad),
        Delivery::Failed(Failure::Sink)
    );
    assert_eq!(bad.resets, 2);
    assert_eq!(c.snapshot().buffered_packets, 0);
}

#[test]
fn shutdown_flushes_external_audio_and_joins_even_on_sink_error_or_panic() {
    struct Buffered {
        frames: usize,
        reset_failure: u8,
    }
    impl Sink for Buffered {
        type Error = ();
        fn reset(&mut self, _: u64) -> Result<(), ()> {
            match self.reset_failure {
                1 => return Err(()),
                2 => panic!("test reset panic"),
                _ => self.frames = 0,
            }
            Ok(())
        }
        fn set_paused(&mut self, _: bool) -> Result<(), ()> {
            Ok(())
        }
        fn write(&mut self, _: u64, pcm: &[f32]) -> Result<usize, ()> {
            self.frames += pcm.len() / 2;
            Ok(pcm.len() / 2)
        }
    }
    for reset_failure in 0..=2 {
        let mut player = Playback::new(Options::default()).unwrap();
        let c = player.control();
        c.select(source(640, 1, Arc::new(AtomicUsize::new(0))), 0)
            .unwrap();
        ready(&c);
        c.set_paused(false).unwrap();
        full(&c);
        let mut sink = Buffered {
            frames: 0,
            reset_failure: 0,
        };
        assert_eq!(player.output().pump(&mut sink), Delivery::Samples(1024));
        assert_eq!(sink.frames, 1024);
        let (tx, rx) = mpsc::channel();
        let exited = Arc::new(AtomicBool::new(false));
        let done = exited.clone();
        c.select(
            Box::new(move |token| {
                tx.send(()).unwrap();
                wait(|| token.is_cancelled());
                done.store(true, Ordering::SeqCst);
                Err(Failure::Open)
            }),
            0,
        )
        .unwrap();
        rx.recv_timeout(Duration::from_secs(5)).unwrap();
        sink.reset_failure = reset_failure;
        let result =
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| player.shutdown(&mut sink)));
        match reset_failure {
            0 => assert_eq!(result.unwrap(), Delivery::Closed),
            1 => assert_eq!(result.unwrap(), Delivery::Failed(Failure::Sink)),
            _ => assert!(result.is_err()),
        }
        assert!(exited.load(Ordering::SeqCst));
        assert!(player.thread.is_none());
        assert_eq!(c.set_paused(false), Err(ControlError::Closed));
        assert_eq!(c.snapshot().buffered_packets, 0);
        sink.reset_failure = 0;
        assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
        assert_eq!(sink.frames, 0);
    }
}

// Models a device owner that services blocking lifecycle work BETWEEN pumps.
// Acks are consumed, including repeated flushes for the same generation.
#[derive(Default)]
struct DeferredSink {
    recording: Recording,
    reset_request: Option<u64>,
    reset_ready: Option<u64>,
    pause_request: Option<bool>,
    pause_ready: Option<bool>,
    pause_requests: Vec<bool>,
    configurations: usize,
    reset_error: bool,
    pause_error: bool,
}
impl Sink for DeferredSink {
    type Error = ();
    fn reset(&mut self, _: u64) -> Result<(), ()> {
        panic!("asynchronous reset must use poll_reset")
    }
    fn set_paused(&mut self, _: bool) -> Result<(), ()> {
        panic!("asynchronous pause must use poll_set_paused")
    }
    fn poll_reset(&mut self, generation: u64) -> Result<bool, ()> {
        self.reset_request = Some(generation);
        if self.reset_error {
            return Err(());
        }
        if self.reset_ready != Some(generation) {
            return Ok(false);
        }
        self.reset_ready = None;
        self.reset_request = None;
        self.pause_request = None;
        self.recording.reset(generation)?;
        Ok(true)
    }
    fn poll_set_paused(&mut self, paused: bool) -> Result<bool, ()> {
        assert!(self.reset_request.is_none());
        self.pause_request = Some(paused);
        self.pause_requests.push(paused);
        if self.pause_error {
            return Err(());
        }
        if self.pause_ready != Some(paused) {
            return Ok(false);
        }
        self.pause_ready = None;
        self.pause_request = None;
        self.recording.set_paused(paused)?;
        Ok(true)
    }
    fn configure(&mut self, layout: OutputLayout, rate: u32) -> Result<bool, ()> {
        assert!(self.reset_request.is_none() && self.pause_request.is_none());
        self.configurations += 1;
        Ok(layout == OutputLayout::Stereo && rate == 48000)
    }
    fn write(&mut self, first: u64, pcm: &[f32]) -> Result<usize, ()> {
        assert!(self.reset_request.is_none() && self.pause_request.is_none());
        self.recording.write(first, pcm)
    }
}
fn deferred_player() -> (Playback, Control, DeferredSink) {
    let mut player = Playback::new(Options::default()).unwrap();
    let control = player.control();
    control
        .select(source(8, 1, Arc::new(AtomicUsize::new(0))), 0)
        .unwrap();
    ready(&control);
    control.set_paused(false).unwrap();
    full(&control);
    let mut sink = DeferredSink::default();
    sink.recording.limit = Some(7);
    sink.reset_ready = Some(control.snapshot().generation);
    sink.pause_ready = Some(false);
    assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
    (player, control, sink)
}
#[test]
fn pending_reset_coalesces_seek_without_publishing_stale_pcm() {
    let (mut player, control, mut sink) = deferred_player();
    control.seek(1024).unwrap();
    full(&control);
    let old_generation = control.snapshot().generation;
    for _ in 0..8 {
        assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
        assert_eq!(control.snapshot().buffered_packets, 2);
    }
    assert_eq!(sink.recording.positions.len(), 1);
    assert_eq!(sink.configurations, 1);
    // Controls remain usable while the device reset is pending.
    let other = control.clone();
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || tx.send(other.seek(13)).unwrap());
    rx.recv_timeout(Duration::from_secs(5)).unwrap().unwrap();
    full(&control);
    let generation = control.snapshot().generation;
    assert_ne!(generation, old_generation);
    sink.reset_ready = Some(old_generation);
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    assert_eq!(sink.reset_request, Some(generation));
    assert_eq!(sink.recording.positions.len(), 1);
    sink.reset_ready = Some(generation);
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    assert_eq!(sink.pause_request, Some(false));
    assert_eq!(sink.configurations, 1);
    sink.pause_ready = Some(false);
    assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
    assert_eq!(sink.recording.positions.last(), Some(&(generation, 13, 7)));
    assert_eq!(sink.configurations, 2);
    sink.reset_ready = Some(generation);
    assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
}
#[test]
fn pending_pause_reversal_requires_latest_acknowledgement() {
    let (mut player, control, mut sink) = deferred_player();
    control.set_paused(true).unwrap();
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    assert_eq!(sink.recording.positions.len(), 1);
    control.set_paused(false).unwrap();
    // A late pause ack cannot authorize resume or bypass its pending request.
    sink.pause_ready = Some(true);
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    assert_eq!(sink.pause_request, Some(false));
    assert_eq!(sink.recording.positions.len(), 1);
    sink.pause_ready = Some(false);
    assert_eq!(player.output().pump(&mut sink), Delivery::Samples(7));
    assert_eq!(sink.recording.positions.last().unwrap().1, 7);
    assert_eq!(sink.pause_requests, [false, true, false, false]);
    control.set_paused(true).unwrap();
    sink.pause_ready = Some(true);
    assert_eq!(player.output().pump(&mut sink), Delivery::Paused);
    sink.reset_ready = Some(control.snapshot().generation);
    assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
}
#[test]
fn shutdown_joins_but_does_not_report_closed_before_reset_ack() {
    let (mut player, control, mut sink) = deferred_player();
    control.set_paused(true).unwrap();
    assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
    assert_eq!(player.shutdown(&mut sink), Delivery::Idle);
    assert!(player.thread.is_none());
    assert!(control.snapshot().closed);
    assert_eq!(control.seek(0), Err(ControlError::Closed));
    assert_eq!(sink.recording.resets.len(), 1);
    sink.pause_ready = Some(true);
    assert_eq!(player.shutdown(&mut sink), Delivery::Idle);
    assert_eq!(sink.recording.positions.len(), 1);
    sink.reset_ready = Some(control.snapshot().generation);
    assert_eq!(player.output().pump(&mut sink), Delivery::Closed);
    assert_eq!(sink.recording.resets.len(), 2);
    // A completed close does not repeatedly flush the hardware.
    assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
    assert_eq!(sink.recording.resets.len(), 2);
}
#[test]
fn asynchronous_lifecycle_errors_fail_closed_and_allow_flush_retry() {
    for pause_error in [false, true] {
        let (mut player, control, mut sink) = deferred_player();
        if pause_error {
            control.set_paused(true).unwrap();
            assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
            sink.pause_error = true;
        } else {
            control.seek(1024).unwrap();
            full(&control);
            assert_eq!(player.output().pump(&mut sink), Delivery::Idle);
            sink.reset_error = true;
        }
        assert_eq!(
            player.output().pump(&mut sink),
            Delivery::Failed(Failure::Sink)
        );
        assert_eq!(control.snapshot().buffered_packets, 0);
        assert_eq!(control.snapshot().failure, Some(Failure::Sink));
        sink.reset_error = false;
        assert_eq!(player.shutdown(&mut sink), Delivery::Idle);
        assert!(player.thread.is_none());
        assert_eq!(sink.recording.positions.len(), 1);
        sink.reset_ready = Some(control.snapshot().generation);
        assert_eq!(player.shutdown(&mut sink), Delivery::Closed);
    }
}
