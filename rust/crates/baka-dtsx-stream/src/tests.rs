use super::*;
use crate::fixture;
use std::{
    cell::RefCell,
    io::{self, Cursor, SeekFrom},
    ops::Range,
    rc::Rc,
};

#[test]
fn native_stream_edit_partial_buffers_cold_warm_seeks_and_end() {
    for (layout, heights) in [
        (OutputLayout::Surround51, false),
        (OutputLayout::Surround514, true),
    ] {
        let channels = layout.channels();
        let options = StreamOptions {
            output_layout: layout,
            ..StreamOptions::default()
        };
        let (data, ranges) = fixture::mp4_layout(9, Some((13, 7 * 1024 + 5)), 1, heights);
        let mut reference_decoder =
            Box::new(baka_dtsx_core::PcmDecoder::with_output_layout(layout));
        let mut reference = Vec::new();
        for range in ranges {
            let mut planes = [[0.; 1024]; 10];
            reference_decoder
                .decode_planar_into(&data[range.start as usize..range.end as usize], &mut planes)
                .unwrap();
            for i in 0..1024 {
                for plane in &planes[..channels] {
                    reference.push(plane[i]);
                }
            }
        }
        let mut stream = Mp4Stream::open(Cursor::new(data), options, Cancellation::new()).unwrap();
        assert_eq!(stream.output_layout(), layout);
        let mut pcm = vec![19.; channels * 31 + 2];
        assert!(matches!(
            stream.poll_into(&mut pcm[..channels - 1]),
            Err(Error::OutputBuffer)
        ));
        assert_eq!(stream.position(), 0);
        for target in [0, 6 * 1024 + 3, 0, 2 * 1024 + 7] {
            stream.seek_to_sample(target).unwrap();
            loop {
                pcm.fill(19.);
                match stream.poll_into(&mut pcm[..channels * 31]).unwrap() {
                    Pull::Samples {
                        first_sample,
                        frames,
                    } => {
                        assert_eq!(first_sample, target);
                        assert_eq!(frames, 31);
                        let start = (13 + first_sample as usize) * channels;
                        assert_eq!(
                            &pcm[..channels * frames],
                            &reference[start..start + channels * frames]
                        );
                        assert!(pcm[channels * frames..].iter().all(|&v| v == 19.));
                        break;
                    }
                    Pull::Progress => (),
                    Pull::End => panic!(),
                }
            }
            assert_eq!(stream.output_layout(), layout);
        }
        let mut position = stream.position();
        loop {
            match stream.poll_into(&mut pcm[..channels * 31]).unwrap() {
                Pull::Samples {
                    first_sample,
                    frames,
                } => {
                    assert_eq!(first_sample, position);
                    let start = (13 + first_sample as usize) * channels;
                    assert_eq!(
                        &pcm[..channels * frames],
                        &reference[start..start + channels * frames]
                    );
                    position += frames as u64;
                }
                Pull::Progress => (),
                Pull::End => break,
            }
        }
        assert_eq!(position, 7 * 1024 + 5);
        assert_eq!(stream.poll_into(&mut []).unwrap(), Pull::End);
    }
}

#[derive(Default)]
struct Controls {
    reads: Vec<Range<u64>>,
    seeks: usize,
    short: Option<usize>,
    fail: bool,
    cancel: Option<Cancellation>,
}
struct Reader {
    data: Cursor<Vec<u8>>,
    controls: Rc<RefCell<Controls>>,
}
impl Read for Reader {
    fn read(&mut self, output: &mut [u8]) -> io::Result<usize> {
        let mut controls = self.controls.borrow_mut();
        let start = self.data.position();
        controls.reads.push(start..start);
        if controls.fail {
            return Err(io::Error::other("test source unavailable"));
        }
        let size = output.len().min(controls.short.unwrap_or(usize::MAX));
        let n = self.data.read(&mut output[..size])?;
        controls.reads.last_mut().unwrap().end += n as u64;
        if let Some(token) = &controls.cancel {
            token.cancel();
        }
        Ok(n)
    }
}
impl Seek for Reader {
    fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
        self.controls.borrow_mut().seeks += 1;
        self.data.seek(position)
    }
}
fn open(
    count: u32,
    edit: Option<(u32, u32)>,
    extra_points: usize,
) -> (Mp4Stream<Reader>, Rc<RefCell<Controls>>, Vec<Range<u64>>) {
    let (data, ranges) = fixture::mp4(count, edit);
    let controls = Rc::new(RefCell::new(Controls::default()));
    let reader = Reader {
        data: Cursor::new(data),
        controls: controls.clone(),
    };
    let options = StreamOptions {
        checkpoint_budget_bytes: cache::Checkpoints::minimum_budget()
            + extra_points * baka_dtsx_core::SessionCheckpoint::maximum_storage_bytes(),
        ..StreamOptions::default()
    };
    let stream = Mp4Stream::open(reader, options, Cancellation::new()).unwrap();
    assert!(controls.borrow().reads.iter().all(|read| {
        ranges
            .iter()
            .all(|packet| read.end <= packet.start || read.start >= packet.end)
    }));
    controls.borrow_mut().reads.clear();
    controls.borrow_mut().seeks = 0;
    (stream, controls, ranges)
}
fn samples(stream: &mut Mp4Stream<Reader>, output: &mut [f32]) -> (u64, usize) {
    loop {
        match stream.poll_into(output).unwrap() {
            Pull::Samples {
                first_sample,
                frames,
            } => return (first_sample, frames),
            Pull::Progress => (),
            Pull::End => panic!("unexpected EOF"),
        }
    }
}

#[test]
fn one_packet_per_poll_and_pending_pcm_backpressure() {
    let (mut stream, controls, ranges) = open(8, None, 3);
    assert_eq!(stream.cache_stats().checkpoints, 1);
    let mut output = [123.; 4096];
    assert_eq!(samples(&mut stream, &mut output[..14]), (0, 7));
    assert_eq!(controls.borrow().reads, ranges[..1]);
    assert!(output[..14].iter().all(|&v| v == 0.));
    assert!(output[14..].iter().all(|&v| v == 123.));
    assert_eq!(samples(&mut stream, &mut output), (7, 1017));
    assert_eq!(controls.borrow().reads.len(), 1);
    assert_eq!(samples(&mut stream, &mut output), (1024, 1024));
    assert_eq!(controls.borrow().reads, ranges[..2]);
}

#[test]
fn invalid_arguments_preserve_pending_output_and_position() {
    let (mut stream, controls, _) = open(4, None, 1);
    samples(&mut stream, &mut [0.; 2]);
    let before = stream.cache_stats();
    let mut odd = [123.; 3];
    assert!(matches!(
        stream.poll_into(&mut odd),
        Err(Error::OutputBuffer)
    ));
    assert_eq!(odd, [123.; 3]);
    assert!(matches!(
        stream.poll_into(&mut []),
        Err(Error::OutputBuffer)
    ));
    assert!(stream.seek_to_sample(4097).is_err());
    assert_eq!(stream.position(), 1);
    assert_eq!(stream.state(), State::Ready);
    assert_eq!(stream.cache_stats(), before);
    assert_eq!(samples(&mut stream, &mut [0.; 2048]), (1, 1023));
    assert_eq!(controls.borrow().reads.len(), 1);
}

#[test]
fn cold_preroll_populates_only_traversed_grid_points() {
    let (mut stream, controls, ranges) = open(16, None, 3);
    assert_eq!(stream.cache_stats().stride_packets, 6);
    let plan = stream.seek_to_sample(9 * 1024 + 19).unwrap();
    assert_eq!(plan.first_packet, Some(0));
    assert_eq!(plan.packets_to_decode, 10);
    assert!(plan.starts_at_origin);
    assert_eq!(stream.cache_stats().checkpoints, 1);
    assert!(controls.borrow().reads.is_empty());
    assert_eq!(controls.borrow().seeks, 0);
    let mut output = [123.; 2];
    for packet in 0..9 {
        assert_eq!(stream.poll_into(&mut output).unwrap(), Pull::Progress);
        assert_eq!(output, [123.; 2]);
        assert_eq!(controls.borrow().reads, ranges[..=packet]);
        assert_eq!(stream.state(), State::Seeking);
        assert_eq!(
            stream.cache_stats().checkpoints,
            if packet < 5 { 1 } else { 2 }
        );
    }
    assert_eq!(samples(&mut stream, &mut output), (9 * 1024 + 19, 1));
    let stats = stream.cache_stats();
    let reads = controls.borrow().reads.len();
    let plan = stream.seek_to_sample(8 * 1024 + 7).unwrap();
    assert_eq!(plan.first_packet, Some(6));
    assert_eq!(plan.packets_to_decode, 3);
    assert!(!plan.starts_at_origin);
    assert_eq!(stream.cache_stats(), stats);
    assert_eq!(controls.borrow().reads.len(), reads);
    assert_eq!(samples(&mut stream, &mut output), (8 * 1024 + 7, 1));
    assert_eq!(&controls.borrow().reads[reads..], &ranges[6..9]);
}

#[test]
fn eof_is_idempotent_and_backward_seek_restores_history() {
    let (mut stream, controls, _) = open(5, None, 2);
    let mut position = 0;
    loop {
        match stream.poll_into(&mut [0.; 38]).unwrap() {
            Pull::Samples {
                first_sample,
                frames,
            } => {
                assert_eq!(first_sample, position);
                position += frames as u64;
            }
            Pull::End => break,
            Pull::Progress => panic!("no preroll expected"),
        }
    }
    assert_eq!(position, 5120);
    let reads = controls.borrow().reads.len();
    assert_eq!(stream.poll_into(&mut []).unwrap(), Pull::End);
    assert_eq!(stream.poll_into(&mut [1.]).unwrap(), Pull::End);
    assert_eq!(stream.seek_to_sample(5120).unwrap().packets_to_decode, 0);
    assert_eq!(controls.borrow().reads.len(), reads);
    assert_eq!(stream.seek_to_sample(3099).unwrap().first_packet, Some(3));
    assert_eq!(samples(&mut stream, &mut [0.; 2]), (3099, 1));
    stream.seek_to_sample(0).unwrap();
    assert_eq!(samples(&mut stream, &mut [0.; 2]), (0, 1));
}

#[test]
fn edited_presentation_trims_both_edges_without_reading_unused_tail() {
    let (mut stream, controls, ranges) = open(10, Some((1537, 2101)), 3);
    assert_eq!(stream.timeline().source_range(), 1537..3638);
    let mut total = 0;
    loop {
        match stream.poll_into(&mut [0.; 102]).unwrap() {
            Pull::Samples {
                first_sample,
                frames,
            } => {
                assert_eq!(first_sample, total);
                total += frames as u64;
            }
            Pull::Progress => assert_eq!(total, 0),
            Pull::End => break,
        }
    }
    assert_eq!(total, 2101);
    assert_eq!(controls.borrow().reads, ranges[..4]);
    assert_eq!(stream.seek_to_sample(1).unwrap().decoder_sample, Some(1538));
    assert_eq!(samples(&mut stream, &mut [0.; 2]), (1, 1));
    assert_eq!(
        stream.seek_to_time_us(u64::MAX).unwrap().decoder_sample,
        None
    );
}

#[test]
fn empty_edit_does_not_read_media() {
    let (data, _) = fixture::mp4_scaled(4, Some((8191, 1)), 2);
    let controls = Rc::new(RefCell::new(Controls::default()));
    let reader = Reader {
        data: Cursor::new(data),
        controls: controls.clone(),
    };
    let mut stream =
        Mp4Stream::open(reader, StreamOptions::default(), Cancellation::new()).unwrap();
    controls.borrow_mut().reads.clear();
    assert_eq!(stream.state(), State::Ended);
    assert_eq!(stream.poll_into(&mut []).unwrap(), Pull::End);
    assert_eq!(stream.seek_to_sample(0).unwrap().first_packet, None);
    assert!(controls.borrow().reads.is_empty());
}

#[test]
fn origin_only_budget_remains_bounded_and_disables_warm_points() {
    let (mut stream, _, _) = open(8, None, 0);
    let before = stream.cache_stats();
    assert_eq!(before.capacity, 1);
    stream.seek_to_sample(8191).unwrap();
    assert_eq!(samples(&mut stream, &mut [0.; 2]), (8191, 1));
    assert_eq!(stream.cache_stats(), before);
    assert_eq!(stream.seek_to_sample(7000).unwrap().first_packet, Some(0));
}

#[test]
fn checkpoint_storage_upper_bound_covers_populated_histories() {
    let (mut stream, _, _) = open(16, None, 3);
    stream.seek_to_sample(16383).unwrap();
    samples(&mut stream, &mut [0.; 2]);
    let stats = stream.cache_stats();
    assert_eq!(stats.checkpoints, 3);
    assert!(stats.retained_bytes <= stats.limit_bytes);
    assert!(
        stats.retained_bytes
            <= cache::Checkpoints::minimum_budget() + 2 * stats.maximum_checkpoint_bytes
    );
}

#[test]
fn cancellation_drops_queued_pcm_and_cache_without_more_io() {
    let (mut stream, controls, _) = open(8, None, 3);
    stream.seek_to_sample(6000).unwrap();
    samples(&mut stream, &mut [0.; 2]);
    let reads = controls.borrow().reads.len();
    stream.cancellation().cancel();
    assert_eq!(stream.state(), State::Cancelled);
    let mut output = [123.; 2048];
    assert!(matches!(
        stream.poll_into(&mut output),
        Err(Error::Cancelled)
    ));
    assert!(output.iter().all(|&v| v == 123.));
    assert_eq!(stream.cache_stats().checkpoints, 0);
    assert!(matches!(stream.seek_to_sample(0), Err(Error::Cancelled)));
    stream.cancel();
    assert_eq!(controls.borrow().reads.len(), reads);
}

#[test]
fn cancel_during_short_packet_read_does_not_retry_or_publish() {
    let (mut stream, controls, _) = open(8, None, 3);
    controls.borrow_mut().short = Some(1);
    controls.borrow_mut().cancel = Some(stream.cancellation());
    let mut output = [123.; 2048];
    assert!(matches!(
        stream.poll_into(&mut output),
        Err(Error::Cancelled)
    ));
    assert_eq!(controls.borrow().reads.len(), 1);
    assert_eq!(stream.cache_stats().checkpoints, 0);
    assert!(output.iter().all(|&v| v == 123.));
}

#[test]
fn cancel_during_index_read_stops_short_read_retries() {
    let (data, _) = fixture::mp4(8, None);
    let token = Cancellation::new();
    let controls = Rc::new(RefCell::new(Controls {
        short: Some(1),
        cancel: Some(token.clone()),
        ..Controls::default()
    }));
    let reader = Reader {
        data: Cursor::new(data),
        controls: controls.clone(),
    };
    assert!(matches!(
        Mp4Stream::open(reader, StreamOptions::default(), token),
        Err(Error::Cancelled)
    ));
    assert_eq!(controls.borrow().reads.len(), 1);
}

#[test]
fn io_failure_is_terminal_and_output_is_transactional() {
    for short in [None, Some(0)] {
        let (mut stream, controls, _) = open(8, None, 3);
        stream.seek_to_sample(7000).unwrap();
        assert_eq!(stream.poll_into(&mut [0.; 2]).unwrap(), Pull::Progress);
        controls.borrow_mut().fail = short.is_none();
        controls.borrow_mut().short = short;
        let mut output = [123.; 2048];
        assert!(matches!(
            stream.poll_into(&mut output),
            Err(Error::Container(_))
        ));
        assert_eq!(stream.state(), State::Failed);
        assert_eq!(stream.cache_stats().checkpoints, 0);
        let reads = controls.borrow().reads.len();
        assert!(matches!(stream.poll_into(&mut output), Err(Error::Failed)));
        assert!(matches!(stream.seek_to_sample(0), Err(Error::Failed)));
        assert_eq!(controls.borrow().reads.len(), reads);
        assert!(output.iter().all(|&v| v == 123.));
    }
}

#[test]
fn corrupt_packet_never_publishes_pcm() {
    let (mut data, _) = fixture::mp4(4, None);
    data[8] ^= 255;
    let mut stream = Mp4Stream::open(
        Cursor::new(data),
        StreamOptions::default(),
        Cancellation::new(),
    )
    .unwrap();
    let mut output = [123.; 2048];
    assert!(stream.poll_into(&mut output).is_err());
    assert_eq!(stream.state(), State::Failed);
    assert!(output.iter().all(|&v| v == 123.));
}

#[test]
fn separate_sources_and_tokens_do_not_share_state() {
    let (mut first, _, _) = open(4, None, 1);
    let (mut second, _, _) = open(8, Some((1537, 3333)), 2);
    assert_eq!(samples(&mut first, &mut [0.; 2]), (0, 1));
    second.seek_to_sample(3100).unwrap();
    first.cancel();
    assert_eq!(samples(&mut second, &mut [0.; 2]), (3100, 1));
    let reader = second.into_source();
    let mut replacement =
        Mp4Stream::open(reader, StreamOptions::default(), Cancellation::new()).unwrap();
    assert_eq!(replacement.cache_stats().checkpoints, 1);
    assert_eq!(samples(&mut replacement, &mut [0.; 2]), (0, 1));
}

#[test]
fn invalid_budgets_are_rejected_before_source_io() {
    for budget in [
        0,
        cache::Checkpoints::minimum_budget() - 1,
        cache::MAX_BUDGET + 1,
        usize::MAX,
    ] {
        let controls = Rc::new(RefCell::new(Controls::default()));
        let reader = Reader {
            data: Cursor::new(vec![]),
            controls: controls.clone(),
        };
        let options = StreamOptions {
            checkpoint_budget_bytes: budget,
            ..StreamOptions::default()
        };
        assert!(matches!(
            Mp4Stream::open(reader, options, Cancellation::new()),
            Err(Error::InvalidOptions(_))
        ));
        assert!(controls.borrow().reads.is_empty());
        assert_eq!(controls.borrow().seeks, 0);
    }
}
