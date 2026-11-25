use super::*;
use std::path::PathBuf;
#[path = "flac_buffer_tests.rs"]
mod flac_buffers;
fn fixture(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/alac")
        .join(name)
}
fn decode(path: &Path) -> (u32, usize, Vec<i32>) {
    let stream = MediaSourceStream::new(Box::new(File::open(path).unwrap()), Default::default());
    let mut hint = Hint::new();
    hint.with_extension(path.extension().unwrap().to_str().unwrap());
    let mut format = symphonia::default::get_probe()
        .probe(
            &hint,
            stream,
            FormatOptions::default(),
            MetadataOptions::default(),
        )
        .unwrap();
    let t = &format.tracks()[0];
    let id = t.id;
    let mut decoder = symphonia::default::get_codecs()
        .make_audio_decoder(
            t.codec_params.as_ref().unwrap().audio().unwrap(),
            &AudioDecoderOptions::default(),
        )
        .unwrap();
    let mut result = vec![];
    let mut rate = 0;
    let mut channels = 0;
    while let Some(packet) = format.next_packet().unwrap() {
        if packet.track_id != id {
            continue;
        }
        let audio = decoder.decode(&packet).unwrap();
        rate = audio.spec().rate();
        channels = audio.spec().channels().count();
        let mut values = vec![];
        audio.copy_to_vec_interleaved::<i32>(&mut values);
        result.extend(values);
    }
    (rate, channels, result)
}
#[test]
fn alac_16_and_24_auto_select_flac_and_preserve_every_sample() {
    for name in ["tone16.m4a", "tone24.m4a", "tone-flac.m4a"] {
        let input = fixture(name);
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("out.flac");
        let mut out = File::create(&dest).unwrap();
        assert_eq!(
            convert(
                &input,
                &mut out,
                Mode::Auto,
                Mp3Bitrate::V0,
                || Ok(()),
                |_, _| {}
            )
            .unwrap(),
            Some(Target::Flac)
        );
        drop(out);
        assert_eq!(decode(&input), decode(&dest), "{name}");
        assert!(std::fs::metadata(&dest).unwrap().len() < decode(&input).2.len() as u64 * 3);
    }
}

#[test]
fn aac_auto_selects_mp3_with_cbr_or_v0_and_a_seek_table() {
    for bitrate in [
        Mp3Bitrate::Cbr192,
        Mp3Bitrate::Cbr256,
        Mp3Bitrate::Cbr320,
        Mp3Bitrate::V0,
    ] {
        let input = fixture("tone-aac.m4a");
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("out.mp3");
        assert_eq!(
            convert(
                &input,
                &mut File::create(&dest).unwrap(),
                Mode::Auto,
                bitrate,
                || Ok(()),
                |_, _| {}
            )
            .unwrap(),
            Some(Target::Mp3)
        );
        let (rate, channels, pcm) = decode(&dest);
        assert_eq!((rate, channels), (44100, 2));
        assert!((pcm.len() as i64 - decode(&input).2.len() as i64).abs() < 5000);
        assert!(pcm.iter().any(|s| s.unsigned_abs() > 1000000));
        let bytes = std::fs::read(&dest).unwrap();
        let marker: &[u8] = if bitrate == Mp3Bitrate::V0 {
            b"Xing"
        } else {
            b"Info"
        };
        assert!(bytes.windows(4).any(|v| v == marker));
        // Inspect every MPEG1 Layer III frame, including the seek frame. CBR
        // must retain the selected bitrate; V0 must actually vary frame rates.
        let rates = mp3_frame_bitrates(&bytes);
        let expected = match bitrate {
            Mp3Bitrate::Cbr192 => Some(192),
            Mp3Bitrate::Cbr256 => Some(256),
            Mp3Bitrate::Cbr320 => Some(320),
            Mp3Bitrate::V0 => None,
        };
        assert!(rates.len() > 20);
        if let Some(expected) = expected {
            assert!(rates.iter().all(|rate| *rate == expected));
        } else {
            assert!(rates.windows(2).any(|r| r[0] != r[1]));
        }
    }
}
fn mp3_frame_bitrates(bytes: &[u8]) -> Vec<u32> {
    let table = [
        0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0,
    ];
    let mut offset = 0;
    let mut rates = Vec::new();
    while offset + 4 <= bytes.len() {
        let h = &bytes[offset..offset + 4];
        assert_eq!(h[0], 0xff);
        assert_eq!(h[1] & 0xfe, 0xfa);
        let bitrate = table[(h[2] >> 4) as usize];
        assert!(bitrate > 0);
        let sample_rate = [44100, 48000, 32000][((h[2] >> 2) & 3) as usize];
        rates.push(bitrate);
        offset += (144000 * bitrate / sample_rate + u32::from((h[2] >> 1) & 1)) as usize;
    }
    assert_eq!(offset, bytes.len());
    rates
}

#[test]
fn lame_hires_resampling_and_mono_preserve_duration() {
    for (rate, channels, output_rate) in [(192000, 2, 48000), (88200, 1, 44100)] {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("out.mp3");
        let mut out = File::create(&dest).unwrap();
        let mut encoder =
            encode::Encoder::new(&mut out, Target::Mp3, rate, channels, 24, Mp3Bitrate::V0)
                .unwrap();
        for start in (0..rate).step_by(4000) {
            let pcm = (start..(start + 4000).min(rate))
                .flat_map(|i| {
                    let s = ((i as f64 * 440. * std::f64::consts::TAU / rate as f64).sin()
                        * 1000000000.) as i32;
                    vec![s; channels]
                })
                .collect::<Vec<_>>();
            encoder.push(&mut out, &pcm).unwrap();
        }
        encoder.finish(&mut out).unwrap();
        drop(out);
        let (rate, count, pcm) = decode(&dest);
        assert_eq!((rate, count), (output_rate, channels));
        assert!((pcm.len() as i64 - output_rate as i64 * channels as i64).abs() < 5000);
        assert!(pcm.iter().any(|s| s.unsigned_abs() > 1000000));
    }
}

#[test]
fn high_rate_flac_encoder_preserves_pcm() {
    for rate in [176400, 192000] {
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("out.flac");
        let pcm = (0..12000)
            .flat_map(|i| [i * 256, -i * 256])
            .collect::<Vec<i32>>();
        let mut out = File::create(&dest).unwrap();
        let mut encoder =
            encode::Encoder::new(&mut out, Target::Flac, rate, 2, 24, Mp3Bitrate::V0).unwrap();
        for block in pcm.chunks(8192) {
            encoder.push(&mut out, block).unwrap();
        }
        encoder.finish(&mut out).unwrap();
        drop(out);
        assert_eq!(decode(&dest), (rate, 2, pcm));
    }
}

#[test]
fn cancellation_and_native_containers_do_not_modify_input() {
    let input = fixture("tone16.m4a");
    let before = std::fs::read(&input).unwrap();
    let mut checks = 0;
    let result = convert(
        &input,
        &mut tempfile::tempfile().unwrap(),
        Mode::Auto,
        Mp3Bitrate::V0,
        || {
            checks += 1;
            if checks > 2 {
                Err("cancelled".into())
            } else {
                Ok(())
            }
        },
        |_, _| {},
    );
    assert_eq!(result.unwrap_err(), "cancelled");
    assert_eq!(before, std::fs::read(&input).unwrap());
    let dir = tempfile::tempdir().unwrap();
    for extension in ["mp3", "flac", "aac", "ogg", "wav", "opus"] {
        let path = dir.path().join(format!("existing.{extension}"));
        std::fs::write(&path, b"untouched native source").unwrap();
        let mut output = tempfile::tempfile().unwrap();
        assert_eq!(
            convert(
                &path,
                &mut output,
                Mode::Auto,
                Mp3Bitrate::V0,
                || Ok(()),
                |_, _| {}
            )
            .unwrap(),
            None
        );
        assert_eq!(output.metadata().unwrap().len(), 0);
        assert_eq!(std::fs::read(&path).unwrap(), b"untouched native source");
    }
    assert_eq!(
        convert(
            &input,
            &mut tempfile::tempfile().unwrap(),
            Mode::Off,
            Mp3Bitrate::V0,
            || Ok(()),
            |_, _| {}
        )
        .unwrap(),
        None
    );
}

#[test]
fn family_extensions_and_unknown_surround_codecs_are_preserved() {
    use symphonia::core::codecs::audio::{CODEC_ID_NULL_AUDIO, well_known::*};
    for name in ["song.mp4", "song.M4A", "song.m4b", "song.m4r"] {
        assert!(is_transcodable_container(Path::new(name)));
    }
    for codec in [
        CODEC_ID_AC3,
        CODEC_ID_EAC3,
        CODEC_ID_AC4,
        CODEC_ID_DCA,
        CODEC_ID_NULL_AUDIO,
    ] {
        assert_eq!(resolve_target(codec), None);
    }
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("surround.m4a");
    let mut bytes = std::fs::read(fixture("tone16.m4a")).unwrap();
    let at = bytes.windows(4).position(|b| b == b"alac").unwrap();
    bytes[at..at + 4].copy_from_slice(b"ac-4");
    std::fs::write(&path, &bytes).unwrap();
    assert_eq!(
        convert(
            &path,
            &mut tempfile::tempfile().unwrap(),
            Mode::Auto,
            Mp3Bitrate::V0,
            || Ok(()),
            |_, _| {}
        )
        .unwrap(),
        None
    );
    assert_eq!(std::fs::read(path).unwrap(), bytes);
}
