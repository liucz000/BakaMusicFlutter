use super::*;
use crate::pcm::tests::synthetic;
use crate::pcm::tests::synthetic_layout;

#[test]
fn native_interleaving_partial_reads_backpressure_restore_and_drain() {
    for (layout, heights) in [
        (OutputLayout::Surround51, false),
        (OutputLayout::Surround514, true),
    ] {
        let channels = layout.channels();
        let mut d = Box::new(DecoderSession::with_output_layout(4096, layout).unwrap());
        let origin = d.checkpoint().unwrap();
        let packet = synthetic_layout(true, heights);
        for byte in &packet[..packet.len() - 1] {
            let fed = d.push(&[*byte]).unwrap();
            assert_eq!((fed.consumed, fed.state), (1, FeedState::NeedInput));
        }
        assert_eq!(
            d.push(&packet[packet.len() - 1..]).unwrap().state,
            FeedState::OutputReady
        );
        assert_eq!(d.push(&packet).unwrap().consumed, 0);
        for (channel, plane) in d.pcm.iter_mut().enumerate() {
            for (i, sample) in plane.iter_mut().enumerate() {
                *sample = (channel * 1024 + i) as f32 / 32768.;
            }
        }
        let mut bad = vec![19.; channels - 1];
        assert_eq!(d.read_into(&mut bad), Err(SessionError::OutputBuffer));
        assert_eq!(bad, vec![19.; channels - 1]);
        assert_eq!(d.pending_sample_frames(), 1024);
        d.finish().unwrap();
        let mut position = 0;
        let mut output = vec![19.; 17 * channels + 3];
        loop {
            output.fill(19.);
            match d.read_into(&mut output[..17 * channels]).unwrap() {
                ReadResult::Samples(chunk) => {
                    assert_eq!(chunk.first_sample, position);
                    assert_eq!(
                        (chunk.channels as usize, chunk.output_layout),
                        (channels, layout)
                    );
                    for i in 0..chunk.frames {
                        for channel in 0..channels {
                            assert_eq!(
                                output[i * channels + channel],
                                (channel * 1024 + position as usize + i) as f32 / 32768.
                            );
                        }
                    }
                    assert!(output[chunk.frames * channels..].iter().all(|&v| v == 19.));
                    position += chunk.frames as u64;
                }
                ReadResult::End => break,
                other => panic!("unexpected {other:?}"),
            }
        }
        assert_eq!(position, 1024);
        d.restore(&origin, 1024 + 9).unwrap();
        assert_eq!(d.push(&packet).unwrap().state, FeedState::Progress);
        d.push(&synthetic_layout(false, heights)).unwrap();
        let ReadResult::Samples(chunk) = d.drain_into(&mut output[..17 * channels]).unwrap() else {
            panic!()
        };
        assert_eq!(
            (chunk.first_sample, chunk.frames, chunk.output_layout),
            (1033, 17, layout)
        );
        d.reset();
        assert_eq!(d.output_layout(), layout);
        assert_eq!(d.restore(&origin, 0), Err(SessionError::ForeignCheckpoint));
        d.push(&packet).unwrap();
        d.cancel();
        assert_eq!(d.pending_sample_frames(), 0);
        assert_eq!(d.output_layout(), layout);
    }
}

#[cfg(feature = "seek-research")]
#[test]
fn reconstruction_cannot_replace_native_output_with_stereo_state() {
    let mut d =
        Box::new(DecoderSession::with_output_layout(4096, OutputLayout::Surround51).unwrap());
    let origin = d.checkpoint().unwrap();
    let packet = synthetic(true);
    let mut stereo = Box::new(PcmDecoder::new());
    stereo.decode_into(&packet, &mut [[0.; 1024]; 2]).unwrap();
    assert_eq!(
        d.restore_reconstruction(&origin, &stereo.checkpoint().unwrap(), packet.len() as u64),
        Err(SessionError::ForeignCheckpoint)
    );
    assert_eq!(d.output_layout(), OutputLayout::Surround51);
    assert_eq!(d.decoded_sample_position(), 0);
}

#[cfg(feature = "seek-research")]
#[test]
fn reconstruction_adoption_binds_generation_clock_packetizer_and_pending_output() {
    let mut original = session();
    let origin = original.checkpoint().unwrap();
    let mut decoder = PcmDecoder::new();
    let first = synthetic(true);
    decoder.decode_into(&first, &mut [[0.; 1024]; 2]).unwrap();
    let state = decoder.checkpoint().unwrap();
    let mut foreign = session();
    assert_eq!(
        foreign.restore_reconstruction(&origin, &state, first.len() as u64),
        Err(SessionError::ForeignCheckpoint)
    );
    assert_eq!(
        original.restore_reconstruction(&origin, &state, 0),
        Err(SessionError::CounterOverflow)
    );
    original.push(&first).unwrap(); // Pending PCM must be discarded on adoption.
    original
        .restore_reconstruction(&origin, &state, first.len() as u64)
        .unwrap();
    assert_eq!(original.pending_sample_frames(), 0);
    assert_eq!(original.decoded_sample_position(), 1024);
    assert_eq!(original.input_position(), first.len() as u64);
    original.push(&synthetic(false)).unwrap();
    assert_eq!(pull_all(&mut original, 1024, 7), 1024);
    original.restore(&origin, 0).unwrap();
    original.push(&first).unwrap();
    assert_eq!(pull_all(&mut original, 0, 1024), 1024);
    original.reset();
    assert_eq!(
        original.restore_reconstruction(&origin, &state, first.len() as u64),
        Err(SessionError::ForeignCheckpoint)
    );
    original.cancel();
    assert_eq!(
        original.restore_reconstruction(&origin, &state, first.len() as u64),
        Err(SessionError::Cancelled)
    );
}

fn session() -> Box<DecoderSession> {
    Box::new(DecoderSession::new(4096).unwrap())
}
fn pull_all(session: &mut DecoderSession, first: u64, chunk: usize) -> usize {
    let mut output = vec![19.; chunk * 2 + 2];
    let mut read = 0;
    while let ReadResult::Samples(info) = session.read_into(&mut output[..chunk * 2]).unwrap() {
        assert_eq!(info.first_sample, first + read as u64);
        assert_eq!((info.channels, info.sample_rate_hz), (2, 48000));
        assert!(output[..info.frames * 2].iter().all(|&x| x == 0.));
        assert_eq!(&output[chunk * 2..], &[19., 19.]);
        read += info.frames;
    }
    read
}

#[test]
fn every_fragment_size_and_partial_output_preserve_sample_clock() {
    let bytes: Vec<_> = [synthetic(true), synthetic(false), synthetic(true)].concat();
    for size in 1..=bytes.len() + 1 {
        let mut d = session();
        let mut consumed = 0;
        let mut sample = 0;
        for fragment in bytes.chunks(size) {
            let mut offset = 0;
            while offset < fragment.len() {
                let result = d.push(&fragment[offset..]).unwrap();
                offset += result.consumed;
                consumed += result.consumed;
                assert!(result.consumed != 0 || result.state == FeedState::OutputReady);
                sample += pull_all(&mut d, sample as u64, 7);
            }
        }
        assert_eq!(consumed, bytes.len());
        assert_eq!(sample, 3072);
        d.finish().unwrap();
        assert_eq!(d.read_into(&mut []).unwrap(), ReadResult::End);
        assert_eq!(d.input_position(), bytes.len() as u64);
    }
}

#[test]
fn backpressure_does_not_consume_next_unit_or_grow_input() {
    let mut d = session();
    let a = synthetic(true);
    let both = [a.clone(), synthetic(false)].concat();
    assert_eq!(
        d.push(&both).unwrap(),
        FeedResult {
            consumed: a.len(),
            state: FeedState::OutputReady
        }
    );
    let before = d.input_position();
    assert_eq!(
        d.push(&both[a.len()..]).unwrap(),
        FeedResult {
            consumed: 0,
            state: FeedState::OutputReady
        }
    );
    assert_eq!(d.input_position(), before);
    assert_eq!(d.buffered_input_bytes(), 0);
    assert_eq!(d.input_capacity(), 4096);
    assert_eq!(d.read_into(&mut [0.; 3]), Err(SessionError::OutputBuffer));
    assert_eq!(d.pending_sample_frames(), 1024);
    assert_eq!(pull_all(&mut d, 0, 1), 1024);
    assert_eq!(
        d.push(&both[a.len()..]).unwrap().consumed,
        both.len() - a.len()
    );
}

#[test]
fn eof_drains_only_queued_samples_and_is_idempotent() {
    let mut d = session();
    assert_eq!(d.push(&[]).unwrap().state, FeedState::NeedInput);
    assert_eq!(d.state(), SessionState::Accepting);
    d.push(&synthetic(true)).unwrap();
    d.finish().unwrap();
    assert_eq!(d.state(), SessionState::Draining);
    assert_eq!(d.push(&synthetic(false)), Err(SessionError::InputClosed));
    assert_eq!(pull_all(&mut d, 0, 255), 1024);
    for _ in 0..3 {
        assert_eq!(d.drain_into(&mut [0.; 2]).unwrap(), ReadResult::End);
    }
    assert_eq!(d.state(), SessionState::Ended);
    assert_eq!(d.decoded_sample_position(), 1024);
}

#[test]
fn empty_eof_and_every_truncated_final_prefix_are_distinct() {
    let mut d = session();
    d.finish().unwrap();
    assert_eq!(d.state(), SessionState::Ended);
    let packet = synthetic(true);
    for size in 1..packet.len() {
        d.reset();
        d.push(&packet[..size]).unwrap();
        assert_eq!(
            d.finish(),
            Err(SessionError::TruncatedInput {
                buffered_bytes: size
            })
        );
        assert_eq!(d.state(), SessionState::Failed);
        assert_eq!(d.read_into(&mut [0.; 2]), Err(SessionError::NeedReset));
    }
}

#[test]
fn checkpoint_is_boundary_only_and_bound_to_session_generation() {
    let mut a = session();
    let mut b = session();
    let first = a.checkpoint().unwrap();
    assert_eq!(b.restore(&first, 0), Err(SessionError::ForeignCheckpoint));
    a.push(&synthetic(true)[..3]).unwrap();
    assert!(matches!(a.checkpoint(), Err(SessionError::Busy)));
    a.restore(&first, 0).unwrap();
    a.push(&synthetic(true)).unwrap();
    assert!(matches!(a.checkpoint(), Err(SessionError::Busy)));
    pull_all(&mut a, 0, 1024);
    let after = a.checkpoint().unwrap();
    assert_eq!((after.packet_index(), after.sample_position()), (1, 1024));
    assert_eq!(after.input_position(), synthetic(true).len() as u64);
    assert!(after.storage_bytes() < 100_000);
    assert_eq!(
        a.restore(&after, 1023),
        Err(SessionError::TargetBeforeCheckpoint)
    );
    assert_eq!(a.decoded_sample_position(), 1024);
    a.reset();
    assert_eq!(a.restore(&first, 0), Err(SessionError::ForeignCheckpoint));
}

#[test]
fn restore_skips_only_before_target_and_can_replay_after_eof() {
    let mut d = session();
    let first = d.checkpoint().unwrap();
    d.push(&synthetic(true)).unwrap();
    pull_all(&mut d, 0, 1024);
    let next = d.checkpoint().unwrap();
    d.finish().unwrap();
    d.restore(&next, 2048 + 19).unwrap();
    assert_eq!(
        d.push(&synthetic(false)).unwrap().state,
        FeedState::Progress
    );
    assert_eq!(d.read_into(&mut [0.; 2]).unwrap(), ReadResult::NeedInput);
    assert!(matches!(d.checkpoint(), Err(SessionError::Busy)));
    d.push(&synthetic(false)).unwrap();
    assert_eq!(pull_all(&mut d, 2067, 31), 1005);
    d.finish().unwrap();
    d.restore(&first, 1024).unwrap();
    d.push(&synthetic(true)).unwrap();
    d.finish().unwrap();
    assert_eq!(d.state(), SessionState::Ended);
    d.restore(&first, 1025).unwrap();
    d.push(&synthetic(true)).unwrap();
    assert_eq!(
        d.finish(),
        Err(SessionError::SeekBeyondEnd {
            requested: 1025,
            end: 1024
        })
    );
}

#[test]
fn corrupt_input_can_restore_valid_checkpoint_but_cancel_invalidates_it() {
    let mut d = session();
    let checkpoint = d.checkpoint().unwrap();
    assert!(matches!(d.push(b"xxxx"), Err(SessionError::Packet(_))));
    assert!(matches!(d.checkpoint(), Err(SessionError::NeedReset)));
    d.restore(&checkpoint, 0).unwrap();
    d.push(&synthetic(true)).unwrap();
    d.cancel();
    assert_eq!(d.pending_sample_frames(), 0);
    assert_eq!(d.read_into(&mut [0.; 2]), Err(SessionError::Cancelled));
    assert_eq!(d.push(&[]), Err(SessionError::Cancelled));
    assert_eq!(
        d.restore(&checkpoint, 0),
        Err(SessionError::ForeignCheckpoint)
    );
    d.reset();
    assert!(d.push(&synthetic(true)).is_ok());
}

#[test]
fn packet_storage_and_counter_overflows_fail_before_pcm_publication() {
    for limit in [0, 3, SESSION_MAX_PACKET_BYTES + 1] {
        assert!(matches!(
            DecoderSession::new(limit),
            Err(SessionError::InvalidPacketLimit)
        ));
    }
    let mut d = Box::new(DecoderSession::new(4).unwrap());
    assert!(matches!(
        d.push(&synthetic(true)),
        Err(SessionError::PacketLimit { .. })
    ));
    assert_eq!(d.pending_sample_frames(), 0);
    let mut d = session();
    d.input_position = u64::MAX;
    assert_eq!(d.push(&[0x40]), Err(SessionError::CounterOverflow));
    d.reset();
    d.next_sample = u64::MAX - 1023;
    assert_eq!(d.push(&synthetic(true)), Err(SessionError::CounterOverflow));
    assert_eq!(d.pending_sample_frames(), 0);
}
