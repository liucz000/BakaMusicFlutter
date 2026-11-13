use super::*;
use crate::fixture;
use crate::{Pull, StreamOptions};
use std::{
    cell::Cell,
    io::{self, Cursor, SeekFrom},
    rc::Rc,
};

fn stream(edit: Option<(u32, u32)>) -> Mp4Stream<Cursor<Vec<u8>>> {
    Mp4Stream::open(
        Cursor::new(fixture::mp4(640, edit).0),
        StreamOptions::default(),
        Cancellation::new(),
    )
    .unwrap()
}
fn read(stream: &mut Mp4Stream<impl Read + Seek>, position: u64, frames: usize) {
    let mut output = vec![89.; frames * 2 + 2];
    loop {
        match stream.poll_into(&mut output[..frames * 2]).unwrap() {
            Pull::Progress => assert!(output.iter().all(|&v| v == 89.)),
            Pull::Samples {
                first_sample,
                frames: n,
            } => {
                assert_eq!(first_sample, position);
                assert!(n > 0 && n <= frames);
                assert!(output[..n * 2].iter().all(|&v| v == 0.));
                assert!(output[n * 2..].iter().all(|&v| v == 89.));
                break;
            }
            Pull::End => panic!("missing reconstructed PCM"),
        }
    }
}
#[test]
fn certified_seek_installs_packet_clock_and_preserves_edits_partial_pull_and_return() {
    for edit in [None, Some((1537, 600 * 1024 + 17))] {
        let mut s = stream(edit);
        let target = 500 * 1024 + 713;
        let prepared = s
            .prepare_seek_to_sample(target, CertifiedSeekOptions::default())
            .unwrap();
        assert!(prepared.stats.reconstructed_packets >= 500);
        assert_eq!(prepared.plan.packets_to_decode, 1);
        assert!(prepared.stats.certified_segments > 0);
        assert!(prepared.stats.maximum_workers <= 8);
        assert!(prepared.stats.compressed_high_water_bytes <= 8 * 1024 * 1024);
        assert_eq!(s.position(), target);
        read(&mut s, target, 7);
        read(&mut s, target + 7, 1);
        s.seek_to_sample(13).unwrap();
        read(&mut s, 13, 3);
        let end = s.timeline().sample_frames();
        s.prepare_seek_to_sample(end - 1, CertifiedSeekOptions::default())
            .unwrap();
        read(&mut s, end - 1, 1);
        assert_eq!(s.poll_into(&mut []).unwrap(), Pull::End);
        s.seek_to_sample(target).unwrap();
        read(&mut s, target, 1);
    }
}
#[test]
fn sparse_or_insufficient_preroll_replays_from_certified_anchor() {
    let mut s = stream(None);
    let result = s
        .prepare_seek_to_sample(
            639 * 1024,
            CertifiedSeekOptions {
                chunk_packets: Some(32),
                warmup_packets: 1024,
                ..CertifiedSeekOptions::default()
            },
        )
        .unwrap();
    // These silent fixtures may converge immediately; exercise the unavailable
    // candidate branch directly below as well, without fabricating real media.
    assert!(result.stats.certified_segments + result.stats.fallback_segments > 1);
    read(&mut s, 639 * 1024, 2);
}
#[test]
fn short_warm_eof_and_budget_fallback_keep_normal_pull_behavior() {
    let mut s = stream(None);
    for sample in [0, 1, 255 * 1024, 256 * 1024, s.timeline().sample_frames()] {
        let prepared = s
            .prepare_seek_to_sample(sample, CertifiedSeekOptions::default())
            .unwrap();
        assert_eq!(prepared.stats.reconstructed_packets, 0);
        if sample < s.timeline().sample_frames() {
            read(&mut s, sample, 1);
        }
    }
    let mut s = stream(None);
    let result = s
        .prepare_seek_to_sample(
            600 * 1024,
            CertifiedSeekOptions {
                compressed_budget_bytes: 1024,
                ..CertifiedSeekOptions::default()
            },
        )
        .unwrap();
    assert!(result.stats.budget_fallback);
    assert_eq!(result.stats.maximum_workers, 0);
    read(&mut s, 600 * 1024, 2);
    let result = s
        .prepare_seek_to_sample(600 * 1024 + 8, CertifiedSeekOptions::default())
        .unwrap();
    assert_eq!(result.stats.reconstructed_packets, 0);
    read(&mut s, 600 * 1024 + 8, 2);
}

#[test]
fn an_existing_nonzero_checkpoint_never_triggers_whole_prefix_reconstruction() {
    let mut s = stream(None);
    for i in 0..320 {
        read(&mut s, i * 1024, 1024);
    }
    let before = s.source.position();
    let prepared = s
        .prepare_seek_to_sample(620 * 1024, CertifiedSeekOptions::default())
        .unwrap();
    assert!(!prepared.plan.starts_at_origin);
    assert!(prepared.plan.packets_to_decode > 256);
    assert_eq!(prepared.stats.reconstructed_packets, 0);
    assert_eq!(s.source.position(), before);
    read(&mut s, 620 * 1024, 1);
}
#[test]
fn invalid_arguments_preserve_pending_pcm_and_other_sources() {
    let mut a = stream(None);
    let mut b = stream(None);
    read(&mut a, 0, 7);
    assert!(
        a.prepare_seek_to_sample(u64::MAX, CertifiedSeekOptions::default())
            .is_err()
    );
    assert!(
        a.prepare_seek_to_sample(
            0,
            CertifiedSeekOptions {
                workers: 9,
                ..CertifiedSeekOptions::default()
            }
        )
        .is_err()
    );
    read(&mut a, 7, 7);
    a.cancel();
    assert!(matches!(
        a.prepare_seek_to_sample(600 * 1024, CertifiedSeekOptions::default()),
        Err(Error::Cancelled)
    ));
    read(&mut b, 0, 1);
}

struct InterruptReader {
    bytes: Cursor<Vec<u8>>,
    calls: Rc<Cell<usize>>,
    at: Rc<Cell<usize>>,
    token: Cancellation,
    fail: bool,
}
impl Read for InterruptReader {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        self.calls.set(self.calls.get() + 1);
        if self.calls.get() == self.at.get() {
            if self.fail {
                return Err(io::Error::other("source entity changed"));
            }
            self.token.cancel();
        }
        self.bytes.read(out)
    }
}
impl Seek for InterruptReader {
    fn seek(&mut self, p: SeekFrom) -> io::Result<u64> {
        self.bytes.seek(p)
    }
}
#[test]
fn cancellation_and_io_failure_during_scan_or_job_loading_are_terminal() {
    for fail in [false, true] {
        for after in [1, 601, 605] {
            let token = Cancellation::new();
            let calls = Rc::new(Cell::new(0));
            let at = Rc::new(Cell::new(usize::MAX));
            let source = InterruptReader {
                bytes: Cursor::new(fixture::mp4(640, None).0),
                calls: calls.clone(),
                at: at.clone(),
                token: token.clone(),
                fail,
            };
            // Rc makes the reader !Send: only owned compressed jobs cross threads.
            let mut s = Mp4Stream::open(source, StreamOptions::default(), token).unwrap();
            at.set(calls.get() + after);
            let result = s.prepare_seek_to_sample(600 * 1024, CertifiedSeekOptions::default());
            assert!(result.is_err());
            assert_eq!(
                s.state(),
                if fail {
                    State::Failed
                } else {
                    State::Cancelled
                }
            );
            assert_eq!(s.cache_stats().checkpoints, 0);
            let mut output = [89.; 2];
            assert!(s.poll_into(&mut output).is_err());
            assert_eq!(output, [89.; 2]);
        }
    }
}

#[test]
fn batched_reads_preserve_sample_gaps_and_packet_boundaries() {
    use baka_dtsx_container::Sample;
    let sample = |offset, size| Sample {
        offset,
        size,
        dts: 0,
        pts: 0,
        duration: 1024,
        is_sync: false,
    };
    let samples = [sample(3, 2), sample(5, 3), sample(17, 2), sample(19, 1)];
    let mut source = Cursor::new((0..32).collect::<Vec<u8>>());
    let mut data = [0; 8];
    worker::load_groups(
        &mut source,
        &samples,
        &[0, 2, 5, 7, 8],
        &mut data,
        &Cancellation::new(),
    )
    .unwrap();
    assert_eq!(data, [3, 4, 5, 6, 7, 17, 18, 19]);
}

#[test]
fn unavailable_candidate_retries_owned_bytes_and_worker_cancellation_publishes_nothing() {
    let mut s = stream(None);
    let span = scan::Span {
        first: 0,
        start: 0,
        end: 16,
        streams: 0,
        candidate: false,
    };
    let job = worker::Job::load(&mut s.source, &s.index, span, &s.cancellation).unwrap();
    let token = Stop {
        source: s.cancellation.clone(),
        workers: Arc::new(AtomicBool::new(false)),
    };
    let attempt = worker::attempt(job, &token);
    assert!(attempt.segment.is_err());
    let anchor = CaptureDecoder::at_sync(0, 0).checkpoint().unwrap();
    let replay = worker::retry(&attempt.job, &anchor, &token).unwrap();
    assert!(replay.initial.same_history(&anchor));
    assert_eq!(replay.summaries.len(), 16);
    token.workers.store(true, Ordering::Release);
    assert!(matches!(
        worker::retry(&attempt.job, &anchor, &token),
        Err(Error::Cancelled)
    ));
}
#[test]
fn native_preparation_retains_native_checkpoint_preroll() {
    for (layout, heights) in [
        (crate::OutputLayout::Surround51, false),
        (crate::OutputLayout::Surround514, true),
    ] {
        let source = std::io::Cursor::new(crate::fixture::mp4_layout(300, None, 1, heights).0);
        let options = crate::StreamOptions {
            output_layout: layout,
            ..Default::default()
        };
        let mut stream =
            crate::Mp4Stream::open(source, options, crate::Cancellation::new()).unwrap();
        let target = 290 * 1024 + 7;
        let prepared = stream
            .prepare_seek_to_sample(target, super::CertifiedSeekOptions::default())
            .unwrap();
        assert!(prepared.plan.starts_at_origin);
        assert_eq!(prepared.stats.reconstructed_packets, 0);
        let mut output = vec![19.; layout.channels() * 3];
        loop {
            match stream.poll_into(&mut output).unwrap() {
                crate::Pull::Samples {
                    first_sample,
                    frames,
                } => {
                    assert_eq!((first_sample, frames), (target, 3));
                    assert_eq!(stream.output_layout(), layout);
                    assert!(output.iter().all(|v| v.is_finite()));
                    break;
                }
                crate::Pull::Progress => (),
                crate::Pull::End => panic!(),
            }
        }
    }
}
