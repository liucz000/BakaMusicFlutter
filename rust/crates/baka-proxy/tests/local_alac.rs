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
