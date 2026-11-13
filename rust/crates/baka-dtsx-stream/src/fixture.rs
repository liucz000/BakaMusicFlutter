// Test-only synthetic silent UHD builder, shared specification with core pcm/tests.rs.
struct Bits(Vec<bool>);
impl Bits {
    fn put(&mut self, value: u32, width: u32) {
        self.0
            .extend((0..width).rev().map(|i| value & (1 << i) != 0));
    }
    fn variable(&mut self, mut value: u32, widths: &[u32]) {
        for (i, &width) in widths.iter().enumerate() {
            if value < 1 << width || i == widths.len() - 1 {
                if i < widths.len() - 1 {
                    self.put(0, 1);
                }
                self.put(value, width);
                return;
            }
            self.put(1, 1);
            value -= 1 << width;
        }
    }
    fn bytes(self) -> Vec<u8> {
        let mut result = vec![0; self.0.len().div_ceil(8)];
        for (i, v) in self.0.iter().enumerate() {
            result[i / 8] |= u8::from(*v) << (7 - i % 8);
        }
        result
    }
}
fn synthetic(sync: bool, heights: bool) -> Vec<u8> {
    let mut ace = Bits(Vec::new());
    ace.put(u32::from(sync), 1);
    if sync {
        ace.put(0, 1);
        ace.put(1, 1);
        ace.put(1, 1);
    }
    ace.put(1, 1); // one streamset, unary-zero terminator
    ace.put(0, 1); // no padding
    ace.put(1, 1); // streamset zero
    if sync {
        ace.put(1, 1);
        ace.put(1, 1);
        if heights {
            ace.put(3, 2);
            ace.put(2, 2); // composition 7
        } else {
            ace.put(0, 2); // composition 2
        }
        ace.put(0, 1);
        ace.put(2, 2);
        ace.put(2, 2); // same fullband bandwidth
    }
    ace.put(2, 5); // LFE payload
    for _ in 0..if heights { 5 } else { 3 } {
        ace.put(1, 1);
        ace.put(1, 2);
    } // 1-byte silent mono/stereo payloads
    let mut audio = ace.bytes();
    audio.extend([0x1e, 0x80]); // resolution 8, no predictor, level 61
    audio.extend(std::iter::repeat_n(0x40, if heights { 5 } else { 3 }));
    let mut frame = Bits(Vec::new());
    frame.put(if sync { 0x40411bf2 } else { 0x71c442e8 }, 32);
    frame.variable(if sync { 19 } else { 6 }, &[5, 8, 10, 12]);
    if sync {
        frame.put(1, 1);
        frame.put(0, 2);
        frame.put(1, 3);
        frame.put(2, 2);
        frame.put(0, 1);
        frame.put(0, 2);
        frame.variable(3, &[6, 9, 12, 15]);
        frame.variable(1, &[2, 4, 6, 8]);
    }
    frame.variable(audio.len() as u32, &[9, 11, 13, 16]);
    let mut result = frame.bytes();
    result.resize(if sync { 20 } else { 7 }, 0);
    if sync {
        let mut crc = 0xffff_u16;
        for &byte in &result[..18] {
            crc ^= u16::from(byte) << 8;
            for _ in 0..8 {
                crc = (crc << 1) ^ if crc & 0x8000 != 0 { 0x1021 } else { 0 };
            }
        }
        result[18..20].copy_from_slice(&crc.to_be_bytes());
        result.extend([1, 0, if heights { 0x38 } else { 0x18 }]);
    }
    result.extend(audio);
    result
}

fn atom(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [(body.len() as u32 + 8).to_be_bytes().as_slice(), kind, body].concat()
}
fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|n| n.to_be_bytes()).collect()
}
fn full(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    atom(kind, &[&[0; 4][..], body].concat())
}
fn timed(kind: &[u8; 4], duration: u32, factor: u32) -> Vec<u8> {
    let mut body = vec![0; if kind == b"mvhd" { 112 } else { 36 }];
    body[12..16].copy_from_slice(&(48000 * factor).to_be_bytes());
    body[16..20].copy_from_slice(&(duration * factor).to_be_bytes());
    atom(kind, &body)
}

/// Original generated silence, one chunk, mdat before moov. Optional edit is in
/// 48 kHz ticks in both clocks. The fixture contains generated silence.
pub(super) fn mp4(count: u32, edit: Option<(u32, u32)>) -> (Vec<u8>, Vec<std::ops::Range<u64>>) {
    mp4_scaled(count, edit, 1)
}
pub(super) fn mp4_scaled(
    count: u32,
    edit: Option<(u32, u32)>,
    factor: u32,
) -> (Vec<u8>, Vec<std::ops::Range<u64>>) {
    mp4_layout(count, edit, factor, false)
}
pub(super) fn mp4_layout(
    count: u32,
    edit: Option<(u32, u32)>,
    factor: u32,
    heights: bool,
) -> (Vec<u8>, Vec<std::ops::Range<u64>>) {
    let packets: Vec<_> = (0..count).map(|i| synthetic(i % 3 == 0, heights)).collect();
    let sizes: Vec<_> = packets.iter().map(|p| p.len() as u32).collect();
    let mut offset = 8;
    let ranges = sizes
        .iter()
        .map(|&size| {
            let start = offset;
            offset += u64::from(size);
            start..offset
        })
        .collect();
    let mut header = vec![0; 96];
    header[3] = 3;
    header[12..16].copy_from_slice(&1_u32.to_be_bytes());
    let mut track = atom(b"tkhd", &header);
    if let Some((start, length)) = edit {
        track.extend(atom(
            b"edts",
            &full(b"elst", &words(&[1, length, start, 0x10000])),
        ));
    }
    let mut media = timed(b"mdhd", count * 1024, factor);
    let mut handler = vec![0; 24];
    handler[8..12].copy_from_slice(b"soun");
    media.extend(atom(b"hdlr", &handler));
    let mut entry = vec![0; 28];
    entry[6..8].copy_from_slice(&1_u16.to_be_bytes());
    entry[16..18].copy_from_slice(&(if heights { 10_u16 } else { 6 }).to_be_bytes());
    entry[18..20].copy_from_slice(&16_u16.to_be_bytes());
    entry[24..28].copy_from_slice(&(48000_u32 << 16).to_be_bytes());
    let mask: u32 = if heights { 0x0180_a03f } else { 0x3f };
    let mut udts = vec![1, 0x20];
    udts.extend(mask.to_be_bytes());
    udts.extend([0x80, 0]);
    entry.extend(atom(b"udts", &udts));
    let description = [words(&[1]), atom(b"dtsx", &entry)].concat();
    let mut tables = full(b"stsd", &description);
    tables.extend(full(b"stsz", &[words(&[0, count]), words(&sizes)].concat()));
    tables.extend(full(b"stsc", &words(&[1, 1, count, 1])));
    tables.extend(full(b"stco", &words(&[1, 8])));
    tables.extend(full(b"stts", &words(&[1, count, 1024 * factor])));
    let reference = [words(&[1]), atom(b"url ", &[0, 0, 0, 1])].concat();
    let mut info = atom(b"dinf", &full(b"dref", &reference));
    info.extend(atom(b"stbl", &tables));
    media.extend(atom(b"minf", &info));
    track.extend(atom(b"mdia", &media));
    let movie = [timed(b"mvhd", count * 1024, factor), atom(b"trak", &track)].concat();
    (
        [atom(b"mdat", &packets.concat()), atom(b"moov", &movie)].concat(),
        ranges,
    )
}
