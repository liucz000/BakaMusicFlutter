use baka_proxy::local_alac::AlacReader;
use sha2::{Digest, Sha256};
use std::{fs::File, io::Write};
fn fixture(name: &str) -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/alac")
        .join(name)
}
#[test]
fn decodes_original_alac_bit_exact_and_seeks_arbitrary_byte_ranges() {
    for bits in [16u16, 24] {
        let mut reader = AlacReader::open(
            File::open(fixture(&format!("tone{bits}.m4a"))).unwrap(),
            0,
            None,
        )
        .unwrap()
        .unwrap();
        let truth: serde_json::Value =
            serde_json::from_slice(&std::fs::read(fixture("expected.json")).unwrap()).unwrap();
        let truth = &truth[bits.to_string()];
        assert_eq!(reader.len(), truth["bytes"].as_u64().unwrap() + 44);
        let mut all = vec![0; reader.len() as usize];
        let mut position = 0;
        while position < all.len() {
            let end = (position + 7777).min(all.len());
            let count = reader
                .read_at(position as u64, &mut all[position..end])
                .unwrap();
            assert!(count > 0);
            position += count;
        }
        assert_eq!(&all[..4], b"RIFF");
        assert_eq!(u16::from_le_bytes(all[34..36].try_into().unwrap()), bits);
        assert_eq!(
            hex::encode(Sha256::digest(&all[44..])),
            truth["sha256"].as_str().unwrap()
        );
        // Backwards/forwards seeks, partial header, unaligned frame bytes and EOF.
        for start in [reader.len() - 17, 44 + 23457, 44, 0, 19, reader.len() / 2] {
            let mut bytes = vec![0; 6001];
            let count = reader.read_at(start, &mut bytes).unwrap();
            assert_eq!(
                &bytes[..count],
                &all[start as usize..start as usize + count]
            );
        }
        assert_eq!(reader.read_at(reader.len(), &mut [0; 12]).unwrap(), 0);
    }
}
#[test]
fn honors_asset_offset_length_and_leaves_other_codecs_untouched() {
    let input = std::fs::read(fixture("tone16.m4a")).unwrap();
    let path = std::env::temp_dir().join(format!("baka-alac-offset-{}.bin", std::process::id()));
    let mut file = File::create(&path).unwrap();
    file.write_all(&vec![7; 123]).unwrap();
    file.write_all(&input).unwrap();
    file.write_all(&vec![9; 57]).unwrap();
    drop(file);
    let mut reader = AlacReader::open(File::open(&path).unwrap(), 123, Some(input.len() as u64))
        .unwrap()
        .unwrap();
    let mut bytes = vec![0; 4000];
    reader.read_at(44, &mut bytes).unwrap();
    let mut original = AlacReader::open(File::open(fixture("tone16.m4a")).unwrap(), 0, None)
        .unwrap()
        .unwrap();
    let mut reference = vec![0; 4000];
    original.read_at(44, &mut reference).unwrap();
    assert_eq!(bytes, reference);
    drop(reader);
    std::fs::remove_file(&path).unwrap();
    let mp3 = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../baka-ffi/tests/tag_fixtures/tone.mp3");
    assert!(
        AlacReader::open(File::open(mp3).unwrap(), 0, None)
            .unwrap()
            .is_none()
    );
    let flac = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../baka-ffi/tests/tag_fixtures/tone.flac");
    assert!(
        AlacReader::open(File::open(flac).unwrap(), 0, None)
            .unwrap()
            .is_none()
    );
    assert!(
        AlacReader::open(
            File::open(fixture("tone16.m4a")).unwrap(),
            0,
            Some(u64::MAX)
        )
        .is_err()
    );
}

fn crc(bytes: &[u8], width: u32, polynomial: u32) -> u32 {
    let mut result = 0u32;
    for byte in bytes {
        result ^= u32::from(*byte) << (width - 8);
        for _ in 0..8 {
            result = (result << 1)
                ^ if result & (1 << (width - 1)) != 0 {
                    polynomial
                } else {
                    0
                };
        }
        result &= (1 << width) - 1;
    }
    result
}

fn hires_flac() -> (Vec<u8>, Vec<u8>) {
    let frames = 16384usize;
    let mut stream_info = vec![0u8; 34];
    stream_info[..2].copy_from_slice(&(frames as u16).to_be_bytes());
    stream_info[2..4].copy_from_slice(&(frames as u16).to_be_bytes());
    stream_info[7..10].copy_from_slice(&((frames * 6 + 12) as u32).to_be_bytes()[1..]);
    let packed = (192000u64 << 44) | (1 << 41) | (23 << 36) | (frames * 2) as u64;
    stream_info[10..18].copy_from_slice(&packed.to_be_bytes());
    let mut source = b"fLaC\x80\x00\x00\x22".to_vec();
    source.extend(stream_info);
    let mut pcm = vec![];
    for packet_index in 0..2 {
        let mut packet = vec![0xff, 0xf8, 0x70, 0x1c, packet_index as u8, 0x3f, 0xff];
        packet.push(crc(&packet, 8, 7) as u8);
        for channel in 0..2 {
            packet.push(2);
            for sample_index in 0..frames {
                let value = ((packet_index * frames + sample_index) as i32)
                    .wrapping_mul(31337 + channel * 271);
                packet.extend_from_slice(&value.to_be_bytes()[1..]);
            }
        }
        packet.extend_from_slice(&(crc(&packet, 16, 0x8005) as u16).to_be_bytes());
        assert!(packet.len() > 32768);
        source.extend(packet);
        for sample_index in 0..frames {
            for channel in 0..2 {
                let value = ((packet_index * frames + sample_index) as i32)
                    .wrapping_mul(31337 + channel * 271);
                pcm.extend_from_slice(&value.to_le_bytes()[..3]);
            }
        }
    }
    (source, pcm)
}

#[test]
fn decodes_192khz_24bit_flac_large_frames_bit_exact_with_provider_bounds_and_seeks() {
    let (source, pcm) = hires_flac();
    let path = std::env::temp_dir().join(format!("baka-flac-offset-{}.bin", std::process::id()));
    let mut file = File::create(&path).unwrap();
    file.write_all(&[7; 123]).unwrap();
    file.write_all(&source).unwrap();
    file.write_all(&[9; 57]).unwrap();
    drop(file);
    let mut reader = AlacReader::open(File::open(&path).unwrap(), 123, Some(source.len() as u64))
        .unwrap()
        .unwrap();
    let mut wave = vec![0; reader.len() as usize];
    let mut position = 0;
    while position < wave.len() {
        let end = (position + 7777).min(wave.len());
        position += reader
            .read_at(position as u64, &mut wave[position..end])
            .unwrap();
    }
    assert_eq!(u32::from_le_bytes(wave[24..28].try_into().unwrap()), 192000);
    assert_eq!(u16::from_le_bytes(wave[22..24].try_into().unwrap()), 2);
    assert_eq!(u16::from_le_bytes(wave[34..36].try_into().unwrap()), 24);
    assert_eq!(&wave[44..], pcm);
    for start in [reader.len() - 17, 44 + 100001, 44, 0, 19, reader.len() / 2] {
        let mut bytes = vec![0; 6001];
        let count = reader.read_at(start, &mut bytes).unwrap();
        assert_eq!(
            &bytes[..count],
            &wave[start as usize..start as usize + count]
        );
    }
    drop(reader);
    std::fs::remove_file(path).unwrap();
}

#[test]
#[ignore = "requires an authorized original FLAC and independent PCM SHA-256"]
fn original_flac_matches_independent_pcm_decode() {
    let path = std::env::var("BAKA_TEST_ORIGINAL_FLAC").unwrap();
    let expected = std::env::var("BAKA_TEST_PCM_SHA256").unwrap();
    let mut reader = AlacReader::open(File::open(path).unwrap(), 0, None)
        .unwrap()
        .unwrap();
    let mut position = 44;
    let mut hash = Sha256::new();
    let mut buffer = vec![0; 65536];
    while position < reader.len() {
        let count = reader.read_at(position, &mut buffer).unwrap();
        assert!(count > 0);
        hash.update(&buffer[..count]);
        position += count as u64;
    }
    assert_eq!(hex::encode(hash.finalize()), expected);
}

#[test]
fn unknown_flac_frame_size_is_decoded_and_truncation_fails_without_silent_pcm() {
    let (mut source, pcm) = hires_flac();
    source[15..18].fill(0);
    let path = std::env::temp_dir().join(format!("baka-flac-unknown-{}.bin", std::process::id()));
    std::fs::write(&path, &source).unwrap();
    let mut reader = AlacReader::open(File::open(&path).unwrap(), 0, None)
        .unwrap()
        .unwrap();
    let mut wave = vec![0; reader.len() as usize];
    assert_eq!(reader.read_at(0, &mut wave).unwrap(), wave.len());
    assert_eq!(&wave[44..], pcm);
    drop(reader);
    source.truncate(source.len() - 100);
    std::fs::write(&path, &source).unwrap();
    let mut reader = AlacReader::open(File::open(&path).unwrap(), 0, None)
        .unwrap()
        .unwrap();
    assert!(reader.read_at(0, &mut wave).is_err());
    drop(reader);
    std::fs::remove_file(path).unwrap();
}
