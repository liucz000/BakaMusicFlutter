#[derive(Default)]
pub struct Writer(Vec<bool>);

impl Writer {
    pub fn field(&mut self, value: u64, width: u8) {
        self.0
            .extend((0..width).rev().map(|shift| value & (1u64 << shift) != 0));
    }

    pub fn variable(&mut self, value: u32, widths: [u8; 4]) {
        let mut remainder = u64::from(value);
        for (index, width) in widths.into_iter().enumerate() {
            if remainder < 1u64 << width || index == 3 {
                if index != 3 {
                    self.field(0, 1);
                }
                self.field(remainder, width);
                return;
            }
            self.field(1, 1);
            remainder -= 1u64 << width;
        }
    }

    pub fn selected(&mut self, width: u8, payload: u32) {
        let index = [4, 8, 16, 32].iter().position(|&w| w == width).unwrap();
        for _ in 0..index {
            self.field(1, 1);
        }
        if index != 3 {
            self.field(0, 1);
        }
        self.field(u64::from(payload), width);
    }

    pub fn bytes(&self) -> Vec<u8> {
        let mut bytes = vec![0; self.0.len().div_ceil(8)];
        for (index, &bit) in self.0.iter().enumerate() {
            if bit {
                bytes[index / 8] |= 0x80 >> (index % 8);
            }
        }
        bytes
    }
}

pub fn checksum(bytes: &mut [u8]) {
    let body = bytes.len() - 2;
    let mut register = 0xffffu32;
    for &byte in &bytes[..body] {
        register ^= u32::from(byte) << 8;
        for _ in 0..8 {
            register <<= 1;
            if register & 0x10000 != 0 {
                register ^= 0x11021;
            }
        }
    }
    bytes[body..].copy_from_slice(&(register as u16).to_be_bytes());
}

#[derive(Debug, Clone)]
pub struct List {
    pub dependent: u8,
    pub update: Option<(u8, u32)>,
}

impl List {
    pub fn updated(dependent: u8, width: u8, value: u32) -> Self {
        Self {
            dependent,
            update: Some((width, value)),
        }
    }
}

#[derive(Debug, Clone, Default)]
pub struct Presentation {
    pub selectable: bool,
    pub dependencies: u32,
    pub lists: Vec<List>,
}

#[derive(Debug, Clone)]
pub struct Metadata {
    pub data: Vec<u8>,
    pub crc: bool,
    pub size: Option<u32>,
}

impl Metadata {
    pub fn new(mut data: Vec<u8>, crc: bool) -> Self {
        if crc {
            data.extend_from_slice(&[0, 0]);
            checksum(&mut data);
        }
        Self {
            data,
            crc,
            size: None,
        }
    }
}

#[derive(Debug, Clone)]
pub struct Audio {
    pub index: u32,
    pub id: Option<u32>,
    pub data: Vec<u8>,
    pub size: Option<u32>,
    pub no_size: bool,
}

impl Audio {
    pub fn new(index: u32, id: u32, data: &[u8]) -> Self {
        Self {
            index,
            id: Some(id),
            data: data.to_vec(),
            size: None,
            no_size: id == 0,
        }
    }

    pub fn inherited(index: u32, data: &[u8]) -> Self {
        Self {
            index,
            id: None,
            data: data.to_vec(),
            size: None,
            no_size: false,
        }
    }

    pub fn inherited_empty(index: u32) -> Self {
        Self {
            no_size: true,
            ..Self::inherited(index, &[])
        }
    }
}

#[derive(Clone)]
pub struct Config {
    pub is_sync: bool,
    pub full_mix: bool,
    pub short_version: bool,
    pub major: u64,
    pub minor: u64,
    pub ftoc: usize,
    pub duration: u64,
    pub duration_multiplier: u64,
    pub clock: u64,
    pub multiplier: u64,
    pub timestamp: Option<u64>,
    pub reserved: bool,
    pub interactive: bool,
    pub presentations: Vec<Presentation>,
    pub presentation_count: Option<u32>,
    pub metadata: Vec<Metadata>,
    pub metadata_count: Option<u32>,
    pub audio: Vec<Audio>,
    pub audio_count: Option<u32>,
    pub pbr: bool,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            is_sync: true,
            full_mix: false,
            short_version: true,
            major: 2,
            minor: 0,
            ftoc: 96,
            duration: 0,
            duration_multiplier: 1,
            clock: 2,
            multiplier: 0,
            timestamp: None,
            reserved: false,
            interactive: false,
            presentations: vec![Presentation::default()],
            presentation_count: None,
            metadata: vec![],
            metadata_count: None,
            audio: vec![Audio::new(0, 1, &[0])],
            audio_count: None,
            pbr: false,
        }
    }
}

impl Config {
    pub fn encode(&self) -> Vec<u8> {
        let mut w = Writer::default();
        w.field(if self.is_sync { 0x40411bf2 } else { 0x71c442e8 }, 32);
        w.variable(self.ftoc as u32 - 1, [5, 8, 10, 12]);
        if self.is_sync {
            w.field(u64::from(self.full_mix), 1);
            if !self.full_mix {
                w.field(u64::from(self.short_version), 1);
                let width = if self.short_version { 3 } else { 6 };
                w.field(self.major - 2, width);
                w.field(self.minor, width);
            }
            w.field(self.duration, 2);
            w.field(self.duration_multiplier, 3);
            w.field(self.clock, 2);
            w.field(u64::from(self.timestamp.is_some()), 1);
            if let Some(timestamp) = self.timestamp {
                w.field(timestamp, 36);
            }
            w.field(self.multiplier, 2);
            if !self.full_mix {
                w.field(u64::from(self.reserved), 1);
                w.field(u64::from(self.interactive), 1);
                w.variable(
                    self.presentation_count
                        .unwrap_or(self.presentations.len() as u32)
                        - 1,
                    [0, 2, 4, 5],
                );
            }
        }
        if !self.full_mix {
            self.write_presentations(&mut w);
        }
        if !self.full_mix {
            w.variable(
                self.metadata_count.unwrap_or(self.metadata.len() as u32),
                [2, 4, 6, 8],
            );
        }
        for chunk in &self.metadata {
            w.variable(
                chunk.size.unwrap_or(chunk.data.len() as u32),
                [6, 9, 12, 15],
            );
            if !self.full_mix {
                w.field(u64::from(chunk.crc), 1);
            }
        }
        if !self.full_mix {
            w.variable(
                self.audio_count.unwrap_or(self.audio.len() as u32),
                [2, 4, 6, 8],
            );
        }
        for chunk in &self.audio {
            if !self.full_mix {
                w.variable(chunk.index, [2, 4, 6, 8]);
            }
            if !self.is_sync && !self.full_mix {
                w.field(u64::from(chunk.id.is_some()), 1);
            }
            if self.is_sync || (!self.full_mix && chunk.id.is_some()) {
                w.variable(chunk.id.unwrap(), [2, 4, 6, 8]);
            }
            if !chunk.no_size {
                w.variable(
                    chunk.size.unwrap_or(chunk.data.len() as u32),
                    [9, 11, 13, 16],
                );
            }
        }
        if self.is_sync && !self.full_mix {
            w.field(u64::from(self.pbr), 1);
        }
        let crc = self.is_sync || !self.full_mix;
        let mut data = w.bytes();
        assert!(
            data.len() <= self.ftoc - if crc { 2 } else { 0 },
            "test FTOC capacity"
        );
        data.resize(self.ftoc, 0);
        if crc {
            checksum(&mut data);
        }
        for chunk in &self.metadata {
            data.extend_from_slice(&chunk.data);
        }
        for chunk in &self.audio {
            data.extend_from_slice(&chunk.data);
        }
        data
    }

    fn write_presentations(&self, w: &mut Writer) {
        for (index, presentation) in self.presentations.iter().enumerate() {
            if self.is_sync {
                w.field(u64::from(presentation.selectable), 1);
                if presentation.selectable && index != 0 {
                    w.field(u64::from(presentation.dependencies), index as u8);
                    for dependent in 0..index {
                        if presentation.dependencies & (1 << dependent) != 0 {
                            w.field(
                                u64::from(
                                    presentation
                                        .lists
                                        .iter()
                                        .any(|list| usize::from(list.dependent) == dependent),
                                ),
                                1,
                            );
                        }
                    }
                }
            }
            for dependent in 0..index {
                if let Some(list) = presentation
                    .lists
                    .iter()
                    .find(|list| usize::from(list.dependent) == dependent)
                {
                    if !self.is_sync {
                        w.field(u64::from(list.update.is_some()), 1);
                    }
                    if let Some((width, value)) = list.update {
                        w.selected(width, value);
                    }
                }
            }
        }
    }
}

pub fn object_list(presentation: u32, ids: &[u32]) -> Vec<u8> {
    let mut w = Writer::default();
    w.field(1, 8);
    w.variable(presentation, [0, 2, 4, 4]);
    w.variable(ids.len() as u32 - 1, [3, 4, 6, 8]);
    for &id in ids {
        w.field(u64::from(id > 15), 1);
        w.field(u64::from(id), if id > 15 { 8 } else { 4 });
    }
    w.bytes()
}
