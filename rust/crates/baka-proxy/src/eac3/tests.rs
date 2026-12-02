use super::*;
use std::io::Cursor;
const SOURCE: &[u8] = include_bytes!("stereo.m4a");
const REFERENCE: &[u8] = include_bytes!("stereo.f32le");
fn open() -> Eac3Reader {
    Eac3Reader::open_media(Box::new(Cursor::new(SOURCE.to_vec()))).unwrap()
}
fn decode() -> Vec<u8> {
    let mut reader = open();
    let mut output = vec![0; reader.len() as usize];
    assert_eq!(reader.read_at(0, &mut output).unwrap(), output.len());
    output
}
#[test]
fn generated_stereo_matches_independent_ffmpeg_pcm() {
    let wav = decode();
    assert_eq!(&wav[..4], b"RIFF");
    assert_eq!(&wav[44..48], &3u32.to_le_bytes());
    let pcm = &wav[68..];
    assert_eq!(pcm.len(), REFERENCE.len());
    let (mut error, mut energy) = (0f64, 0f64);
    for (a, b) in pcm
        .as_chunks::<4>()
        .0
        .iter()
        .zip(REFERENCE.as_chunks::<4>().0.iter())
    {
        let a = f32::from_le_bytes(*a);
        let b = f32::from_le_bytes(*b);
        assert!(a.is_finite());
        error += f64::from(a - b).powi(2);
        energy += f64::from(b).powi(2);
    }
    assert!(energy > 1.0);
    assert!(
        error / energy < 0.0001,
        "relative PCM error {}",
        error / energy
    );
}
#[test]
fn unaligned_ranges_and_replayed_seeks_are_byte_exact() {
    let expected = decode();
    let mut reader = open();
    for (offset, length) in [
        (0, 1),
        (63, 17),
        (4099, 1031),
        (69, 11),
        (expected.len() - 19, 40),
        (0, 120),
        (120, 187),
    ] {
        let mut actual = vec![0; length];
        let count = reader.read_at(offset as u64, &mut actual).unwrap();
        assert_eq!(
            &actual[..count],
            &expected[offset..(offset + length).min(expected.len())]
        );
    }
}
#[test]
fn rejects_truncated_media() {
    let mut bytes = SOURCE.to_vec();
    bytes.truncate(bytes.len() - 32);
    let result = Eac3Reader::open_media(Box::new(Cursor::new(bytes))).and_then(|mut r| {
        let mut output = vec![0; r.len() as usize];
        r.read_at(0, &mut output)
    });
    assert!(result.is_err());
}
#[test]
fn joc_speaker_order_is_explicit() {
    let labels = [
        "FL", "FR", "FC", "LFE", "Lb", "Rb", "Ls", "Rs", "TFL", "TFR", "TBL", "TBR",
    ]
    .map(str::to_owned);
    let (mask, order, _) = wave_order(&labels).unwrap();
    assert_eq!(mask, 0x2d63f);
    assert_eq!(order, (0..12).collect::<Vec<_>>());
    assert!(wave_order(&["FL".into(), "L".into()]).is_err());
    assert!(wave_order(&["unknown".into()]).is_err());
}

/// Optional local integration evidence; the input is deliberately never bundled.
#[test]
#[ignore = "requires BAKA_EAC3_TEST_MEDIA pointing to authorized local E-AC-3 MP4"]
fn optional_real_media_decodes_and_replays() {
    let path = std::env::var_os("BAKA_EAC3_TEST_MEDIA")
        .expect("set BAKA_EAC3_TEST_MEDIA to authorized local media");
    let mut reader = Eac3Reader::open_media(Box::new(std::fs::File::open(path).unwrap())).unwrap();
    let metadata = reader.metadata().clone();
    eprintln!("output: {metadata:?}");
    let mut header = [0; 68];
    reader.read_at(0, &mut header).unwrap();
    let mut chunk = vec![0; 65536];
    let mut offset = 68;
    let mut energy = 0f64;
    while offset < reader.len() {
        let count = reader.read_at(offset, &mut chunk).unwrap();
        assert!(count > 0);
        for sample in chunk[..count].as_chunks::<4>().0.iter() {
            let value = f32::from_le_bytes(*sample);
            assert!(value.is_finite());
            energy += f64::from(value).powi(2);
        }
        offset += count as u64;
    }
    assert!(energy > 0.0);
    let mut a = vec![0; 4099];
    let mut b = vec![0; 4099];
    reader.read_at(75, &mut a).unwrap();
    reader.read_at(75, &mut b).unwrap();
    assert_eq!(a, b);
}

#[test]
fn edit_lists_cannot_silently_change_the_pcm_timeline() {
    let payload = [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 96, 0, 0, 1, 0, 0, 1, 0, 0];
    let atom = |name: &[u8], data: &[u8]| {
        [(data.len() as u32 + 8).to_be_bytes().as_slice(), name, data].concat()
    };
    let mut movie_header = [0u8; 24];
    movie_header[12..16].copy_from_slice(&1000u32.to_be_bytes());
    let input = atom(
        b"moov",
        &[
            atom(b"mvhd", &movie_header),
            atom(b"trak", &atom(b"edts", &atom(b"elst", &payload))),
        ]
        .concat(),
    );
    let mut source = SharedSource(Arc::new(Mutex::new(Box::new(Cursor::new(input)))));
    let edits = inspect_edits(&mut source).unwrap();
    assert!(
        edits
            .validate_duration(48000, 48000)
            .unwrap_err()
            .to_string()
            .contains("timeline edits")
    );
}

#[test]
fn generated_surround_preserves_discrete_programme_channels() {
    let source = include_bytes!("surround.m4a");
    let reference = include_bytes!("surround.f32le");
    let mut reader = Eac3Reader::open_media(Box::new(Cursor::new(source.to_vec()))).unwrap();
    assert_eq!(reader.metadata().channels, 6);
    assert_eq!(reader.metadata().channel_mask, 0x60f);
    let mut actual = vec![0; reader.len() as usize];
    reader.read_at(0, &mut actual).unwrap();
    assert_eq!(actual.len() - 68, reference.len());
    let mut error = [0f64; 6];
    let mut energy = [0f64; 6];
    for (i, (a, b)) in actual[68..]
        .as_chunks::<4>()
        .0
        .iter()
        .zip(reference.as_chunks::<4>().0.iter())
        .enumerate()
    {
        let a = f32::from_le_bytes(*a);
        let b = f32::from_le_bytes(*b);
        error[i % 6] += f64::from(a - b).powi(2);
        energy[i % 6] += f64::from(b).powi(2);
    }
    for channel in 0..6 {
        assert!(energy[channel] > 0.01);
        assert!(
            error[channel] / energy[channel] < 0.0001,
            "channel{channel} relative PCM error {}",
            error[channel] / energy[channel]
        );
    }
}

#[test]
fn replay_propagates_source_cancellation() {
    use std::sync::atomic::{AtomicBool, Ordering};
    struct Cancellable {
        data: Cursor<Vec<u8>>,
        cancelled: Arc<AtomicBool>,
    }
    impl Read for Cancellable {
        fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
            if self.cancelled.load(Ordering::SeqCst) {
                return Err(io::Error::new(
                    io::ErrorKind::Interrupted,
                    "source cancelled",
                ));
            }
            self.data.read(out)
        }
    }
    impl Seek for Cancellable {
        fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
            self.data.seek(to)
        }
    }
    impl MediaSource for Cancellable {
        fn is_seekable(&self) -> bool {
            true
        }
        fn byte_len(&self) -> Option<u64> {
            Some(self.data.get_ref().len() as u64)
        }
    }
    let cancelled = Arc::new(AtomicBool::new(false));
    let mut reader = Eac3Reader::open_media(Box::new(Cancellable {
        data: Cursor::new(SOURCE.to_vec()),
        cancelled: cancelled.clone(),
    }))
    .unwrap();
    cancelled.store(true, Ordering::SeqCst);
    // Probe may wrap the transport error; cancellation must still abort the read.
    assert!(reader.read_at(100, &mut [0; 19]).is_err());
}

#[test]
fn synthetic_joc_mp4_preserves_layout_trim_tail_and_replay() {
    let input = include_bytes!("synthetic-joc.mp4");
    let mut reader = Eac3Reader::open_media(Box::new(Cursor::new(input.to_vec()))).unwrap();
    let metadata = reader.metadata();
    assert!(metadata.is_joc);
    assert_eq!(metadata.channels, 12);
    assert_eq!(metadata.channel_mask, 0x2d63f);
    assert_eq!(metadata.sample_frames, 128 * 1536);
    assert_eq!(
        metadata.speakers,
        [
            "FL", "FR", "FC", "LFE", "BL", "BR", "SL", "SR", "TFL", "TFR", "TBL", "TBR"
        ]
    );
    assert_eq!(reader.trim, 32);
    assert_eq!(reader.len(), 68 + 128 * 1536 * 12 * 4);
    // Independent raw-core output establishes the exact linked-gain trim, not
    // just equal-length all-zero output after an accidental causal609 trim.
    let mut decoder = NativeEac3Decoder::new().unwrap();
    let raw = include_bytes!("../../../baka-eac3/tests/fixtures/synthetic-joc.ec3");
    let mut samples = Vec::new();
    for fragment in raw.chunks(4096) {
        decoder.push_bytes(fragment).unwrap();
        while let Some(frame) = decoder.receive_frame() {
            samples.extend(frame.interleaved_f32);
        }
    }
    decoder.finish().unwrap();
    while let Some(frame) = decoder.receive_frame() {
        samples.extend(frame.interleaved_f32);
    }
    assert_eq!(samples.len(), (128 * 1536 + 32) * 12);
    let expected: Vec<u8> = samples[32 * 12..]
        .iter()
        .flat_map(|s| s.to_le_bytes())
        .collect();
    let mut wav = vec![0; reader.len() as usize];
    assert_eq!(reader.read_at(0, &mut wav).unwrap(), wav.len());
    assert_eq!(&wav[68..], expected);
    assert!(reader.verified_end);
    assert_eq!(reader.read_at(reader.len(), &mut [0; 8]).unwrap(), 0);
    for (offset, size) in [(69, 301), (250001, 997), (68, 65), (wav.len() - 17, 31)] {
        let mut range = vec![0; size];
        let count = reader.read_at(offset as u64, &mut range).unwrap();
        assert_eq!(
            &range[..count],
            &wav[offset..(offset + size).min(wav.len())]
        );
    }
}

#[test]
fn identity_edit_duration_admits_only_nearest_movie_tick_rounding() {
    let edits = |scale, duration| Edits {
        timescale: scale,
        durations: vec![duration],
        media_start: 0,
    };
    // 48 kHz audio whose exact duration lies half way between 1 ms ticks.
    // Rounding either way is valid, without modifying the 4824 PCM frames.
    assert!(edits(1000, 100).validate_duration(48000, 4824).is_ok());
    assert!(edits(1000, 101).validate_duration(48000, 4824).is_ok());
    assert!(edits(1000, 99).validate_duration(48000, 4824).is_err());
    assert!(edits(1000, 102).validate_duration(48000, 4824).is_err());
    // One additional PCM sample crosses the half-tick boundary.
    assert!(edits(1000, 100).validate_duration(48000, 4825).is_err());
    assert!(edits(1000, 101).validate_duration(48000, 4823).is_err());
    assert!(edits(48000, 4824).validate_duration(48000, 4824).is_ok());
    assert!(edits(48000, 4823).validate_duration(48000, 4824).is_err());
    assert!(edits(0, 100).validate_duration(48000, 4824).is_err());
    assert!(edits(1000, 0).validate_duration(48000, 4824).is_err());
    assert!(edits(1000, 100).validate_duration(0, 4824).is_err());
}

#[test]
fn rounded_identity_edit_preserves_exact_pcm_and_rejects_shortening() {
    fn with_edit(duration: u32) -> Vec<u8> {
        let mut source = SOURCE.to_vec();
        let locate =
            |bytes: &[u8], name: &[u8]| bytes.windows(4).position(|v| v == name).unwrap() - 4;
        let movie = locate(&source, b"moov");
        let track = locate(&source, b"trak");
        let header = locate(&source, b"mvhd");
        source[header + 20..header + 24].copy_from_slice(&1001u32.to_be_bytes());
        let track_size = u32::from_be_bytes(source[track..track + 4].try_into().unwrap());
        let movie_size = u32::from_be_bytes(source[movie..movie + 4].try_into().unwrap());
        let mut edit = vec![];
        edit.extend_from_slice(&36u32.to_be_bytes());
        edit.extend_from_slice(b"edts");
        edit.extend_from_slice(&28u32.to_be_bytes());
        edit.extend_from_slice(b"elst");
        edit.extend_from_slice(&0u32.to_be_bytes());
        edit.extend_from_slice(&1u32.to_be_bytes());
        edit.extend_from_slice(&duration.to_be_bytes());
        edit.extend_from_slice(&0u32.to_be_bytes());
        edit.extend_from_slice(&[0, 1, 0, 0]);
        source.splice(
            track + track_size as usize..track + track_size as usize,
            edit,
        );
        source[track..track + 4].copy_from_slice(&(track_size + 36).to_be_bytes());
        source[movie..movie + 4].copy_from_slice(&(movie_size + 36).to_be_bytes());
        source
    }
    // 4608 audio samples = 96.096 ticks at movie scale1001, rounded to96.
    let expected = decode();
    let mut reader = Eac3Reader::open_media(Box::new(Cursor::new(with_edit(96)))).unwrap();
    assert_eq!(reader.metadata().sample_frames, 4608);
    let mut actual = vec![0; reader.len() as usize];
    reader.read_at(0, &mut actual).unwrap();
    assert_eq!(actual, expected);
    for duration in [0, 95, 97] {
        assert!(Eac3Reader::open_media(Box::new(Cursor::new(with_edit(duration)))).is_err());
    }
}
