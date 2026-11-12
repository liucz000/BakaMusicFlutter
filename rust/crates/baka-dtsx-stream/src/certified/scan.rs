use super::*;
use baka_dtsx_container::Mp4Index;
use baka_dtsx_core::{AceFrameParser, FrameParser};

pub(super) struct Packet {
    sync: usize,
    streams: u64,
}
pub(super) struct Scan {
    packets: Vec<Packet>,
    pub input_bytes: u64,
}
#[derive(Clone, Copy)]
pub(super) struct Span {
    pub first: usize,
    pub start: usize,
    pub end: usize,
    pub streams: u64,
    pub candidate: bool,
}
impl Scan {
    pub fn job(&self, start: usize, end: usize, warmup: usize) -> Span {
        let warm = start.saturating_sub(warmup);
        let first = self.packets[warm].sync;
        let candidate = first != usize::MAX && start - first <= 1024;
        let first = if candidate { first } else { start };
        Span {
            first,
            start,
            end,
            streams: self.packets[first].streams,
            candidate,
        }
    }
}
pub(super) fn read<R: Read + Seek>(
    reader: &mut R,
    index: &Mp4Index,
    count: usize,
    buffer: &mut [u8],
    token: &Cancellation,
) -> Result<Scan> {
    let mut packets = Vec::new();
    packets
        .try_reserve_exact(count)
        .map_err(|_| Error::Allocation)?;
    let mut transport = FrameParser::new();
    let mut headers = AceFrameParser::new();
    let mut streams = 0_u64;
    let mut input_bytes = 0_u64;
    let mut sync = usize::MAX;
    let mut next_offset = None;
    for i in 0..count {
        token.check()?;
        let sample = index
            .samples()
            .get(i)
            .ok_or(Error::Invariant("missing scan sample"))?;
        let bytes = read_packet(reader, sample, buffer, token, &mut next_offset)?;
        token.check()?;
        let frame = transport
            .parse(&buffer[..bytes])
            .map_err(SessionError::Packet)?;
        let ace = headers
            .parse(frame.audio)
            .map_err(|_| Error::Invariant("invalid reconstruction ACE header"))?;
        if frame.consumed != bytes || ace.info.streamset_id != 0 {
            return Err(Error::Invariant(
                "reconstruction requires complete streamset-zero packets",
            ));
        }
        if frame.is_sync && ace.info.is_sync {
            sync = i;
        }
        packets.push(Packet { sync, streams });
        streams = streams
            .checked_add(ace.streams().len() as u64)
            .ok_or(Error::Invariant("substream count overflow"))?;
        input_bytes = input_bytes
            .checked_add(bytes as u64)
            .ok_or(Error::Invariant("input position overflow"))?;
    }
    Ok(Scan {
        packets,
        input_bytes,
    })
}

/// The scan exclusively owns the reader between packets. Only skip seeking when
/// its last successful read ended exactly at the next indexed sample; gaps and
/// reverse chunk order still seek. Short-read retries retain token checks.
fn read_packet<R: Read + Seek>(
    reader: &mut R,
    sample: &baka_dtsx_container::Sample,
    buffer: &mut [u8],
    token: &Cancellation,
    next_offset: &mut Option<u64>,
) -> Result<usize> {
    let size = sample.size as usize;
    let output = buffer
        .get_mut(..size)
        .ok_or(baka_dtsx_container::Error::BufferTooSmall { needed: size })?;
    let previous = next_offset.take();
    let mut reader = crate::source::Checked::new(reader, token);
    if previous != Some(sample.offset) {
        reader
            .seek(std::io::SeekFrom::Start(sample.offset))
            .map_err(baka_dtsx_container::Error::from)?;
    }
    reader
        .read_exact(output)
        .map_err(baka_dtsx_container::Error::from)?;
    *next_offset = sample.offset.checked_add(u64::from(sample.size));
    Ok(size)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{self, Cursor, SeekFrom};

    struct Counted {
        data: Cursor<Vec<u8>>,
        seeks: usize,
        reads: usize,
        cancel_at: usize,
        token: Cancellation,
    }
    impl Read for Counted {
        fn read(&mut self, output: &mut [u8]) -> io::Result<usize> {
            self.reads += 1;
            if self.reads == self.cancel_at {
                self.token.cancel();
            }
            let size = output.len().min(2);
            self.data.read(&mut output[..size])
        }
    }
    impl Seek for Counted {
        fn seek(&mut self, pos: SeekFrom) -> io::Result<u64> {
            self.seeks += 1;
            self.data.seek(pos)
        }
    }
    fn sample(offset: u64, size: u32) -> baka_dtsx_container::Sample {
        baka_dtsx_container::Sample {
            offset,
            size,
            dts: 0,
            pts: 0,
            duration: 1024,
            is_sync: false,
        }
    }
    fn reader() -> Counted {
        Counted {
            data: Cursor::new((0..32).collect()),
            seeks: 0,
            reads: 0,
            cancel_at: usize::MAX,
            token: Cancellation::new(),
        }
    }

    #[test]
    fn adjacent_packets_skip_seeks_but_gaps_and_reverse_offsets_do_not() {
        let mut reader = reader();
        let token = reader.token.clone();
        let mut next = None;
        let mut output = [0; 5];
        for (offset, size, seeks) in [(3, 5, 1), (8, 3, 1), (17, 4, 2), (1, 3, 3)] {
            assert_eq!(
                read_packet(
                    &mut reader,
                    &sample(offset, size),
                    &mut output,
                    &token,
                    &mut next
                )
                .unwrap(),
                size as usize
            );
            assert_eq!(
                &output[..size as usize],
                &(offset as u8..(offset + u64::from(size)) as u8).collect::<Vec<_>>()
            );
            assert_eq!(reader.seeks, seeks);
        }
        assert_eq!(reader.reads, 9);
    }

    #[test]
    fn failed_reads_do_not_retain_a_sequential_cursor_and_cancel_stops_retries() {
        for cancel in [false, true] {
            let mut reader = reader();
            let token = reader.token.clone();
            let mut next = Some(0);
            let mut output = [0; 5];
            if cancel {
                reader.cancel_at = 1;
            } else {
                reader.data = Cursor::new(vec![0; 2]);
            }
            assert!(
                read_packet(&mut reader, &sample(0, 5), &mut output, &token, &mut next).is_err()
            );
            assert_eq!(next, None);
            assert_eq!(reader.seeks, 0);
            assert_eq!(reader.reads, if cancel { 1 } else { 2 });
        }
    }
}
