use baka_dtsx_container::{DtsConfig, Error, Limits, Mp4Index, Options};
use std::io::{self, Cursor, Read, Seek, SeekFrom};
use std::ops::Range;

fn atom(kind: &[u8; 4], data: &[u8]) -> Vec<u8> {
    let mut result = ((data.len() + 8) as u32).to_be_bytes().to_vec();
    result.extend(kind);
    result.extend(data);
    result
}

fn full(kind: &[u8; 4], version: u8, data: &[u8]) -> Vec<u8> {
    let mut body = vec![version, 0, 0, 0];
    body.extend(data);
    atom(kind, &body)
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|n| n.to_be_bytes()).collect()
}

fn table(kind: &[u8; 4], version: u8, rows: &[&[u32]]) -> Vec<u8> {
    let mut body = (rows.len() as u32).to_be_bytes().to_vec();
    for row in rows {
        body.extend(words(row));
    }
    full(kind, version, &body)
}

#[derive(Clone, Copy)]
enum SizeEncoding {
    Variable,
    Fixed,
    Compact(u8),
}

struct Fixture {
    sizes: Vec<u32>,
    per_chunk: Vec<u32>,
    encoding: SizeEncoding,
    co64: bool,
    header_v1: bool,
    ctts: Option<(u8, Vec<(u32, u32)>)>,
    edit: Option<(u8, i64, u32)>,
    sync: Option<Vec<u32>>,
    tracks: Vec<(u32, [u8; 4])>,
}

impl Default for Fixture {
    fn default() -> Self {
        Self {
            sizes: vec![3, 4, 5],
            per_chunk: vec![2, 1],
            encoding: SizeEncoding::Variable,
            co64: false,
            header_v1: false,
            ctts: None,
            edit: None,
            sync: Some(vec![1, 3]),
            tracks: vec![(1, *b"dtsx")],
        }
    }
}

impl Fixture {
    fn moov(&self, offsets: &[u64]) -> Vec<u8> {
        let mut movie = self.timed_header(b"mvhd", 1000, 64);
        for &(id, kind) in &self.tracks {
            movie.extend(self.track(id, &kind, offsets));
        }
        atom(b"moov", &movie)
    }

    fn timed_header(&self, kind: &[u8; 4], scale: u32, duration: u64) -> Vec<u8> {
        let mut body = vec![0; if self.header_v1 { 32 } else { 20 }];
        body[0] = u8::from(self.header_v1);
        if self.header_v1 {
            body[20..24].copy_from_slice(&scale.to_be_bytes());
            body[24..32].copy_from_slice(&duration.to_be_bytes());
        } else {
            body[12..16].copy_from_slice(&scale.to_be_bytes());
            body[16..20].copy_from_slice(&(duration as u32).to_be_bytes());
        }
        body.resize(if kind == b"mvhd" { 112 } else { 36 }, 0);
        atom(kind, &body)
    }

    fn track(&self, id: u32, kind: &[u8; 4], offsets: &[u64]) -> Vec<u8> {
        let mut header = vec![0; 96];
        header[0] = u8::from(self.header_v1);
        header[3] = 3;
        let id_offset = if self.header_v1 { 20 } else { 12 };
        header[id_offset..id_offset + 4].copy_from_slice(&id.to_be_bytes());
        let mut track = atom(b"tkhd", &header);
        if let Some((version, time, rate)) = self.edit {
            let mut body = 1_u32.to_be_bytes().to_vec();
            if version == 1 {
                body.extend(64_u64.to_be_bytes());
                body.extend(time.to_be_bytes());
            } else {
                body.extend(64_u32.to_be_bytes());
                body.extend((time as i32).to_be_bytes());
            }
            body.extend(rate.to_be_bytes());
            track.extend(atom(b"edts", &full(b"elst", version, &body)));
        }
        let mut media = self.timed_header(b"mdhd", 48000, self.sizes.len() as u64 * 1024);
        let mut handler = vec![0; 24];
        handler[8..12].copy_from_slice(b"soun");
        media.extend(atom(b"hdlr", &handler));
        let mut entry = vec![0; 28];
        entry[6..8].copy_from_slice(&1_u16.to_be_bytes());
        entry[16..18].copy_from_slice(&6_u16.to_be_bytes());
        entry[18..20].copy_from_slice(&16_u16.to_be_bytes());
        entry[24..28].copy_from_slice(&(48000_u32 << 16).to_be_bytes());
        entry.extend(atom(b"udts", &[1, 0x20, 0, 0, 0, 0x3f, 0x80, 0]));
        let mut description = 1_u32.to_be_bytes().to_vec();
        description.extend(atom(kind, &entry));
        let mut samples = full(b"stsd", 0, &description);
        samples.extend(self.size_table());
        let rows: Vec<[u32; 3]> = self
            .per_chunk
            .iter()
            .enumerate()
            .map(|(i, &count)| [i as u32 + 1, count, 1])
            .collect();
        samples.extend(table(
            b"stsc",
            0,
            &rows.iter().map(|r| &r[..]).collect::<Vec<_>>(),
        ));
        let mut chunk_data = (offsets.len() as u32).to_be_bytes().to_vec();
        for &offset in offsets {
            if self.co64 {
                chunk_data.extend(offset.to_be_bytes());
            } else {
                chunk_data.extend((offset as u32).to_be_bytes());
            }
        }
        samples.extend(full(
            if self.co64 { b"co64" } else { b"stco" },
            0,
            &chunk_data,
        ));
        samples.extend(table(b"stts", 0, &[&[self.sizes.len() as u32, 1024]]));
        if let Some((version, runs)) = &self.ctts {
            let rows: Vec<[u32; 2]> = runs.iter().map(|&(n, delta)| [n, delta]).collect();
            samples.extend(table(
                b"ctts",
                *version,
                &rows.iter().map(|r| &r[..]).collect::<Vec<_>>(),
            ));
        }
        if let Some(sync) = &self.sync {
            let mut data = (sync.len() as u32).to_be_bytes().to_vec();
            data.extend(words(sync));
            samples.extend(full(b"stss", 0, &data));
        }
        let mut reference = 1_u32.to_be_bytes().to_vec();
        reference.extend(atom(b"url ", &[0, 0, 0, 1]));
        let mut info = atom(b"dinf", &full(b"dref", 0, &reference));
        info.extend(atom(b"stbl", &samples));
        media.extend(atom(b"minf", &info));
        track.extend(atom(b"mdia", &media));
        atom(b"trak", &track)
    }

    fn size_table(&self) -> Vec<u8> {
        let mut data = Vec::new();
        let count = self.sizes.len() as u32;
        match self.encoding {
            SizeEncoding::Variable => {
                data.extend(words(&[0, count]));
                data.extend(words(&self.sizes));
            }
            SizeEncoding::Fixed => data.extend(words(&[self.sizes[0], count])),
            SizeEncoding::Compact(bits) => {
                data.extend(words(&[u32::from(bits), count]));
                match bits {
                    4 => {
                        for pair in self.sizes.chunks(2) {
                            data.push(((pair[0] << 4) | pair.get(1).copied().unwrap_or(0)) as u8);
                        }
                    }
                    8 => data.extend(self.sizes.iter().map(|&n| n as u8)),
                    16 => data.extend(self.sizes.iter().flat_map(|&n| (n as u16).to_be_bytes())),
                    _ => panic!("invalid fixture field width"),
                }
                return full(b"stz2", 0, &data);
            }
        }
        full(b"stsz", 0, &data)
    }

    fn offsets(&self, payload: u64) -> Vec<u64> {
        let mut offsets = Vec::new();
        let (mut position, mut sample) = (payload, 0);
        for &count in &self.per_chunk {
            offsets.push(position);
            for _ in 0..count {
                position += u64::from(self.sizes[sample]);
                sample += 1;
            }
        }
        offsets
    }

    fn file(&self, tail_moov: bool, extended: bool, zero_mdat: bool) -> (Vec<u8>, Range<u64>) {
        assert!(!tail_moov || !zero_mdat);
        let bytes = self.sizes.iter().sum::<u32>() as usize;
        let moov_size = self.moov(&vec![0; self.per_chunk.len()]).len() as u64;
        let mdat_start = if tail_moov { 0 } else { moov_size };
        let payload = mdat_start + if extended { 16 } else { 8 };
        let moov = self.moov(&self.offsets(payload));
        let mut mdat = Vec::new();
        if extended {
            mdat.extend(words(&[1]));
            mdat.extend(b"mdat");
            mdat.extend((bytes as u64 + 16).to_be_bytes());
        } else {
            mdat.extend(words(&[if zero_mdat { 0 } else { bytes as u32 + 8 }]));
            mdat.extend(b"mdat");
        }
        mdat.extend((0..bytes).map(|n| n as u8 + 1));
        let file = if tail_moov {
            [mdat, moov].concat()
        } else {
            [moov, mdat].concat()
        };
        (file, payload..payload + bytes as u64)
    }
}

// A sparse source that records each physical read and can deliberately return
// short reads. A >4 GiB test never allocates or reads that entire logical file.
struct Source {
    segments: Vec<(u64, Vec<u8>)>,
    length: u64,
    position: u64,
    reads: Vec<Range<u64>>,
    max_read: usize,
}
impl Source {
    fn contiguous(data: Vec<u8>) -> Self {
        Self {
            length: data.len() as u64,
            segments: vec![(0, data)],
            position: 0,
            reads: Vec::new(),
            max_read: usize::MAX,
        }
    }
}
impl Read for Source {
    fn read(&mut self, output: &mut [u8]) -> io::Result<usize> {
        let n = (self.length.saturating_sub(self.position))
            .min(output.len().min(self.max_read) as u64) as usize;
        let end = self.position + n as u64;
        output[..n].fill(0);
        for (start, bytes) in &self.segments {
            let from = self.position.max(*start);
            let to = end.min(start + bytes.len() as u64);
            if from < to {
                output[(from - self.position) as usize..(to - self.position) as usize]
                    .copy_from_slice(&bytes[(from - start) as usize..(to - start) as usize]);
            }
        }
        self.reads.push(self.position..end);
        self.position = end;
        Ok(n)
    }
}
impl Seek for Source {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        let target = match from {
            SeekFrom::Start(n) => i128::from(n),
            SeekFrom::Current(n) => i128::from(self.position) + i128::from(n),
            SeekFrom::End(n) => i128::from(self.length) + i128::from(n),
        };
        self.position = u64::try_from(target).map_err(|_| io::ErrorKind::InvalidInput)?;
        Ok(self.position)
    }
}

fn read(data: Vec<u8>) -> Result<Mp4Index, Error> {
    Mp4Index::read(&mut Cursor::new(data), Options::default())
}

fn body(data: &[u8], kind: &[u8; 4]) -> usize {
    data.windows(4).position(|s| s == kind).unwrap() + 4
}

fn patch(data: &mut [u8], kind: &[u8; 4], offset: usize, value: u32) {
    let at = body(data, kind) + offset;
    data[at..at + 4].copy_from_slice(&value.to_be_bytes());
}

#[test]
fn indexes_front_and_tail_moov_without_reading_audio() {
    for (tail, extended, zero) in [
        (false, false, false),
        (true, false, false),
        (true, true, false),
        (false, false, true),
    ] {
        let (data, payload) = Fixture::default().file(tail, extended, zero);
        let mut source = Source::contiguous(data);
        source.max_read = 3;
        let index = Mp4Index::read(&mut source, Options::default()).unwrap();
        assert!(
            source
                .reads
                .iter()
                .all(|r| r.end <= payload.start || r.start >= payload.end)
        );
        assert_eq!(
            index.samples().iter().map(|s| s.pts).collect::<Vec<_>>(),
            [0, 1024, 2048]
        );
        assert_eq!(
            index.samples().iter().map(|s| s.offset).collect::<Vec<_>>(),
            [payload.start, payload.start + 3, payload.start + 7]
        );
        assert_eq!(index.max_sample_bytes(), 5);
        assert_eq!(index.sync_before(1), Some(0));
        assert_eq!(index.sync_before(2), Some(2));
        source.reads.clear();
        let mut buffer = [0xaa; 9];
        assert_eq!(index.read_sample(&mut source, 1, &mut buffer).unwrap(), 4);
        assert_eq!(buffer, [4, 5, 6, 7, 0xaa, 0xaa, 0xaa, 0xaa, 0xaa]);
        assert!(
            source
                .reads
                .iter()
                .all(|r| r.start >= payload.start + 3 && r.end <= payload.start + 7)
        );
        assert_eq!(source.reads.iter().map(|r| r.end - r.start).sum::<u64>(), 4);
        source.reads.clear();
        assert!(matches!(
            index.read_sample(&mut source, 2, &mut buffer[..4]),
            Err(Error::BufferTooSmall { needed: 5 })
        ));
        assert!(index.read_sample(&mut source, 3, &mut buffer).is_err());
        assert!(source.reads.is_empty());
    }
}

#[test]
fn fixed_and_compact_sizes_include_odd_nibble_count() {
    for encoding in [
        SizeEncoding::Fixed,
        SizeEncoding::Compact(4),
        SizeEncoding::Compact(8),
        SizeEncoding::Compact(16),
    ] {
        let fixture = Fixture {
            sizes: if matches!(encoding, SizeEncoding::Fixed) {
                vec![4; 3]
            } else {
                vec![3, 4, 5]
            },
            encoding,
            ..Fixture::default()
        };
        let index = read(fixture.file(false, false, false).0).unwrap();
        assert_eq!(
            index.samples().iter().map(|s| s.size).collect::<Vec<_>>(),
            fixture.sizes
        );
    }
}

#[test]
fn co64_handles_sparse_file_beyond_four_gib() {
    let fixture = Fixture {
        co64: true,
        header_v1: true,
        ..Fixture::default()
    };
    let at = (1_u64 << 32) + 256;
    let mut header = words(&[1]);
    header.extend(b"free");
    header.extend(at.to_be_bytes());
    let moov = fixture.moov(&fixture.offsets(at + 8));
    let mdat = atom(b"mdat", &(1..=12).collect::<Vec<_>>());
    let mut source = Source {
        segments: vec![(0, header), (at, mdat), (at + 20, moov.clone())],
        length: at + 20 + moov.len() as u64,
        position: 0,
        reads: Vec::new(),
        max_read: usize::MAX,
    };
    let index = Mp4Index::read(&mut source, Options::default()).unwrap();
    assert_eq!(index.samples()[0].offset, at + 8);
    assert!(source.reads.iter().map(|r| r.end - r.start).sum::<u64>() < 4096);
    let mut out = [0; 5];
    index.read_sample(&mut source, 2, &mut out).unwrap();
    assert_eq!(out, [8, 9, 10, 11, 12]);
}

#[test]
fn composition_and_edit_preserve_signed_timestamps() {
    for header_v1 in [false, true] {
        let fixture = Fixture {
            header_v1,
            ctts: Some((1, vec![(1, (-32_i32) as u32), (2, 16)])),
            edit: Some((u8::from(header_v1), 1024, 0x10000)),
            ..Fixture::default()
        };
        let index = read(fixture.file(false, false, false).0).unwrap();
        assert_eq!(
            index.samples().iter().map(|s| s.pts).collect::<Vec<_>>(),
            [-1056, 16, 1040]
        );
        assert_eq!(index.samples()[1].dts, 1024);
        assert_eq!(index.edit.unwrap().duration_movie_ticks, 64);
        assert_eq!(index.movie_timescale, 1000);
    }
    let fixture = Fixture {
        ctts: Some((0, vec![(3, u32::MAX)])),
        ..Fixture::default()
    };
    assert_eq!(
        read(fixture.file(false, false, false).0).unwrap().samples()[0].pts,
        i64::from(u32::MAX)
    );
}

#[test]
fn absent_and_empty_sync_tables_are_distinct() {
    let mut fixture = Fixture {
        sync: None,
        ..Fixture::default()
    };
    assert!(
        read(fixture.file(false, false, false).0)
            .unwrap()
            .samples()
            .iter()
            .all(|s| s.is_sync)
    );
    fixture.sync = Some(vec![]);
    let index = read(fixture.file(false, false, false).0).unwrap();
    assert!(index.samples().iter().all(|s| !s.is_sync));
    assert_eq!(index.sync_before(2), None);
}

#[test]
fn selects_tracks_and_rejects_duplicate_ids() {
    let mut fixture = Fixture {
        tracks: vec![(1, *b"dtsx"), (2, *b"dtsx")],
        ..Fixture::default()
    };
    let data = fixture.file(false, false, false).0;
    assert!(matches!(read(data.clone()), Err(Error::AmbiguousTracks)));
    let index = Mp4Index::read(
        &mut Cursor::new(data.clone()),
        Options {
            track_id: Some(2),
            ..Options::default()
        },
    )
    .unwrap();
    assert_eq!(index.track_id, 2);
    assert!(matches!(
        Mp4Index::read(
            &mut Cursor::new(data),
            Options {
                track_id: Some(3),
                ..Options::default()
            }
        ),
        Err(Error::TrackNotFound)
    ));
    fixture.tracks[1].0 = 1;
    assert!(matches!(
        read(fixture.file(false, false, false).0),
        Err(Error::Invalid("duplicate track ID"))
    ));
}

#[test]
fn unrelated_audio_and_dtsy_do_not_hide_dtsx() {
    let fixture = Fixture {
        tracks: vec![(1, *b"mp4a"), (2, *b"dtsy"), (3, *b"dtsx")],
        ..Fixture::default()
    };
    let data = fixture.file(false, false, false).0;
    assert_eq!(read(data.clone()).unwrap().track_id, 3);
    assert!(matches!(
        Mp4Index::read(
            &mut Cursor::new(data),
            Options {
                track_id: Some(2),
                ..Options::default()
            }
        ),
        Err(Error::Unsupported("DTS UHD Profile 3"))
    ));
}

#[test]
fn rejects_bad_sample_table_relationships() {
    let base = Fixture::default().file(false, false, false).0;
    for (kind, offset, value) in [
        (*b"stsc", 8, 0),
        (*b"stsc", 20, 1),
        (*b"stsc", 12, 0),
        (*b"stsc", 12, 4),
        (*b"stsc", 16, 2),
        (*b"stsc", 20, 3),
        (*b"stts", 8, 0),
        (*b"stts", 8, 2),
        (*b"stts", 12, 0),
        (*b"stss", 8, 0),
        (*b"stss", 12, 1),
        (*b"stss", 12, 4),
        (*b"stsz", 12, 0),
        (*b"stsz", 8, u32::MAX),
        (*b"stco", 4, u32::MAX),
        (*b"mdhd", 16, 12),
        (*b"mdhd", 12, 0),
        (*b"tkhd", 12, 0),
        (*b"stsd", 4, 2),
    ] {
        let mut data = base.clone();
        patch(&mut data, &kind, offset, value);
        assert!(read(data).is_err(), "accepted {kind:?}, {offset}, {value}");
    }
}

#[test]
fn rejects_offsets_outside_payload_or_overlapping_chunks() {
    let (base, payload) = Fixture::default().file(false, false, false);
    for offset in [0, payload.start - 1, payload.end - 6, u64::from(u32::MAX)] {
        let mut data = base.clone();
        patch(&mut data, b"stco", 8, offset as u32);
        assert!(matches!(
            read(data),
            Err(Error::Invalid("chunk outside mdat"))
        ));
    }
    let mut data = base;
    patch(&mut data, b"stco", 12, payload.start as u32 + 2);
    assert!(matches!(
        read(data),
        Err(Error::Invalid("overlapping chunks"))
    ));
    let fixture = Fixture {
        co64: true,
        ..Fixture::default()
    };
    let mut data = fixture.file(false, false, false).0;
    let at = body(&data, b"co64") + 8;
    data[at..at + 8].copy_from_slice(&(u64::MAX - 1).to_be_bytes());
    assert!(matches!(
        read(data),
        Err(Error::Invalid("sample offset overflow"))
    ));
}

#[test]
fn multiple_mdat_ranges_and_reverse_chunk_order() {
    let fixture = Fixture::default();
    let dummy = fixture.moov(&[0, 0]);
    let at = dummy.len() as u64;
    // Decode chunk 1 lives after chunk 2 in the file.
    let movie = fixture.moov(&[at + 21, at + 8]);
    let mut file = movie;
    file.extend(atom(b"mdat", &[8, 9, 10, 11, 12]));
    file.extend(atom(b"mdat", &[1, 2, 3, 4, 5, 6, 7]));
    let index = read(file.clone()).unwrap();
    assert_eq!(index.samples()[2].offset, at + 8);
    patch(&mut file, b"stco", 8, (at + 8) as u32);
    assert!(matches!(
        read(file),
        Err(Error::Invalid("chunk outside mdat"))
    ));
}

#[test]
fn enforces_each_resource_limit() {
    let data = Fixture::default().file(false, false, false).0;
    for limits in [
        Limits {
            max_moov_bytes: 8,
            ..Limits::default()
        },
        Limits {
            max_metadata_bytes: 8,
            ..Limits::default()
        },
        Limits {
            max_samples: 2,
            ..Limits::default()
        },
        Limits {
            max_sample_bytes: 4,
            ..Limits::default()
        },
        Limits {
            max_boxes: 1,
            ..Limits::default()
        },
        Limits {
            max_tracks: 0,
            ..Limits::default()
        },
    ] {
        assert!(matches!(
            Mp4Index::read(
                &mut Cursor::new(&data),
                Options {
                    limits,
                    track_id: None
                }
            ),
            Err(Error::Limit(_))
        ));
    }
}

#[test]
fn truncation_at_every_position_fails_without_panicking() {
    let data = Fixture::default().file(false, false, false).0;
    for n in 0..data.len() {
        assert!(read(data[..n].to_vec()).is_err(), "accepted prefix {n}");
    }
}

#[test]
fn deterministic_corruption_is_bounded() {
    let base = Fixture::default().file(false, false, false).0;
    let mut state = 0x159f_bca9_u32;
    for _ in 0..5000 {
        let mut data = base.clone();
        for _ in 0..4 {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            let offset = state as usize % data.len();
            data[offset] ^= (state >> 16) as u8;
        }
        let _ = read(data);
    }
}

#[test]
fn rejects_fragmentation_external_references_and_invalid_edits() {
    let base = Fixture::default().file(false, false, false).0;
    for extra in [atom(b"moof", &[]), atom(b"moov", &atom(b"mvex", &[]))] {
        assert!(read([extra, base.clone()].concat()).is_err());
    }
    let mut data = base;
    patch(&mut data, b"url ", 0, 0);
    assert!(matches!(
        read(data),
        Err(Error::Unsupported("external data reference"))
    ));
    for (time, rate) in [(-1, 0x10000), (0, 0), (0, 0x20000), (3072, 0x10000)] {
        let fixture = Fixture {
            edit: Some((0, time, rate)),
            ..Fixture::default()
        };
        assert!(read(fixture.file(false, false, false).0).is_err());
    }
}

#[test]
fn rejects_bad_box_sizes_and_supports_extended_child_headers() {
    let base = Fixture::default().file(true, false, false).0;
    for size in [1, 7, u32::MAX] {
        let mut data = base.clone();
        data[..4].copy_from_slice(&size.to_be_bytes());
        assert!(read(data).is_err());
    }
    let mut data = base.clone();
    let movie = body(&data, b"moov") - 8;
    let length = data.len() - movie;
    data[movie..movie + 4].copy_from_slice(&1_u32.to_be_bytes());
    data.splice(movie + 8..movie + 8, (length as u64 + 8).to_be_bytes());
    // An extended mvhd child does not alter any mdat offsets in this tail-moov fixture.
    let at = body(&data, b"mvhd") - 8;
    let length = u32::from_be_bytes(data[at..at + 4].try_into().unwrap());
    data[at..at + 4].copy_from_slice(&1_u32.to_be_bytes());
    data.splice(at + 8..at + 8, (u64::from(length) + 8).to_be_bytes());
    let movie_length = (data.len() - movie) as u64;
    data[movie + 8..movie + 16].copy_from_slice(&movie_length.to_be_bytes());
    assert_eq!(read(data).unwrap().samples().len(), 3);
    let mut zero_moov = base;
    zero_moov[movie..movie + 4].fill(0);
    assert!(read(zero_moov).is_ok());
}

#[test]
fn udts_validates_scope_and_frequency_multiplier() {
    let raw = [1, 0x20, 0, 0, 0, 0x3f, 0x80, 0];
    let parsed = DtsConfig::parse(&raw).unwrap();
    assert_eq!(
        (
            parsed.profile,
            parsed.sample_rate_hz,
            parsed.frame_duration_ticks
        ),
        (2, 48000, 1024)
    );
    let mut multiplied = raw;
    multiplied[6] = 0xa0;
    assert_eq!(DtsConfig::parse(&multiplied).unwrap().sample_rate_hz, 96000);
    for (byte, value) in [
        (0, 5),
        (1, 0xe0),
        (1, 0x21),
        (5, 0),
        (6, 0x84),
        (7, 0x80),
        (7, 0x40),
        (7, 0x20),
        (7, 1),
    ] {
        let mut broken = raw;
        broken[byte] = value;
        assert!(DtsConfig::parse(&broken).is_err());
    }
    assert!(DtsConfig::parse(&raw[..7]).is_err());
    assert!(DtsConfig::parse(&[raw.to_vec(), vec![0]].concat()).is_err());
}
