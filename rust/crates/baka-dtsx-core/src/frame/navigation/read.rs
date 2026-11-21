use super::{
    AudioHistory, AudioLocation, Corruption, MAX_CHUNKS, MAX_FRAME_BYTES, MAX_FTOC_BYTES,
    MetadataLocation, NavigationFrame, NavigationParameters, ParseError, Presentations, State,
    StreamVersion, Unsupported, crc16, header, marker,
};
use crate::bits::Bits;

pub(super) fn parse<'a>(
    input: &'a [u8],
    previous: Option<&State>,
) -> Result<(NavigationFrame<'a>, State), ParseError> {
    let (is_sync, ftoc, mut bits) = read_header(input, previous)?;
    let (mut state, timestamp) = read_state(&mut bits, is_sync, previous)?;
    let full_mix = state.parameters.full_channel_mix;
    state.presentations.read(&mut bits, is_sync, full_mix)?;
    let (metadata, metadata_count, audio_start) =
        read_metadata(&mut bits, is_sync, full_mix, ftoc.len())?;
    let (audio, audio_count, consumed) =
        read_audio(&mut bits, &mut state.audio, is_sync, full_mix, audio_start)?;
    // Full-mix ACE ends after audio size, as verified on real inputs. The
    // generic non-full-mix syntax has its own smoothing flag on sync frames.
    if !full_mix && is_sync && header(bits.read(1))? != 0 {
        return Err(ParseError::Unsupported(Unsupported::PeakBitRateSmoothing));
    }
    let bytes = input.get(..consumed).ok_or(ParseError::NeedMoreData {
        minimum_bytes: consumed,
    })?;
    validate_metadata_crc(bytes, &metadata[..metadata_count])?;
    state.audio.finish_frame();
    Ok((
        NavigationFrame {
            parameters: state.parameters,
            is_sync,
            timestamp,
            ftoc,
            consumed,
            bytes,
            presentations: state.presentations,
            metadata,
            metadata_count,
            audio,
            audio_count,
        },
        state,
    ))
}

fn read_header<'a>(
    input: &'a [u8],
    previous: Option<&State>,
) -> Result<(bool, &'a [u8], Bits<'a>), ParseError> {
    let is_sync = marker(input)?;
    let mut prefix = Bits::new(input, 32);
    let ftoc_bytes = prefix
        .variable([5, 8, 10, 12])
        .map_err(|minimum_bytes| ParseError::NeedMoreData { minimum_bytes })?
        as usize
        + 1;
    if ftoc_bytes > MAX_FTOC_BYTES || ftoc_bytes < prefix.position.div_ceil(8) {
        return Err(ParseError::Corrupt(Corruption::HeaderBounds));
    }
    let ftoc = input.get(..ftoc_bytes).ok_or(ParseError::NeedMoreData {
        minimum_bytes: ftoc_bytes,
    })?;
    let crc_present = is_sync
        || !previous
            .ok_or(ParseError::NeedRandomAccess)?
            .parameters
            .full_channel_mix;
    let header_bytes = ftoc_bytes
        .checked_sub(if crc_present { 2 } else { 0 })
        .filter(|&n| n >= prefix.position.div_ceil(8))
        .ok_or(ParseError::Corrupt(Corruption::HeaderBounds))?;
    if crc_present
        && crc16(&ftoc[..header_bytes])
            != u16::from_be_bytes([ftoc[header_bytes], ftoc[header_bytes + 1]])
    {
        return Err(ParseError::Corrupt(Corruption::Crc));
    }
    Ok((
        is_sync,
        ftoc,
        Bits::new(&ftoc[..header_bytes], prefix.position),
    ))
}

fn read_state(
    bits: &mut Bits<'_>,
    is_sync: bool,
    previous: Option<&State>,
) -> Result<(State, Option<u64>), ParseError> {
    if is_sync {
        let (parameters, timestamp) = read_parameters(bits)?;
        Ok((
            State {
                parameters,
                presentations: Presentations::default(),
                audio: AudioHistory::default(),
            },
            timestamp,
        ))
    } else {
        Ok((*previous.ok_or(ParseError::NeedRandomAccess)?, None))
    }
}

fn read_metadata(
    bits: &mut Bits<'_>,
    is_sync: bool,
    full_mix: bool,
    start: usize,
) -> Result<([MetadataLocation; MAX_CHUNKS], usize, usize), ParseError> {
    let count = read_count(bits, full_mix.then_some(usize::from(is_sync)))?;
    let mut metadata = [MetadataLocation::default(); MAX_CHUNKS];
    let mut consumed = start;
    for location in &mut metadata[..count] {
        let size = header(bits.variable([6, 9, 12, 15]))?;
        if size > 32767 {
            return Err(ParseError::Corrupt(Corruption::ChunkSize));
        }
        let crc = !full_mix && header(bits.read(1))? != 0;
        if crc && size < 2 {
            return Err(ParseError::Corrupt(Corruption::ChunkSize));
        }
        *location = MetadataLocation {
            start: consumed as u32,
            size: size as u16,
            crc,
        };
        consumed = advance(consumed, size as usize)?;
    }
    Ok((metadata, count, consumed))
}

fn read_audio(
    bits: &mut Bits<'_>,
    history: &mut AudioHistory,
    is_sync: bool,
    full_mix: bool,
    start: usize,
) -> Result<([AudioLocation; MAX_CHUNKS], usize, usize), ParseError> {
    let count = read_count(bits, full_mix.then_some(1))?;
    let mut audio = [AudioLocation::default(); MAX_CHUNKS];
    let mut consumed = start;
    history.begin_frame(is_sync);
    for location in &mut audio[..count] {
        let (index, id, size) = history.read(bits, is_sync, full_mix)?;
        *location = AudioLocation {
            start: consumed as u32,
            size,
            index,
            id,
        };
        consumed = advance(consumed, usize::from(size))?;
    }
    Ok((audio, count, consumed))
}

fn read_parameters(bits: &mut Bits<'_>) -> Result<(NavigationParameters, Option<u64>), ParseError> {
    let full_mix = header(bits.read(1))? != 0;
    let version = if full_mix {
        StreamVersion { major: 2, minor: 0 }
    } else {
        let width = if header(bits.read(1))? != 0 { 3 } else { 6 };
        let major = header(bits.read(width))? as u8 + 2;
        let minor = header(bits.read(width))? as u8;
        StreamVersion { major, minor }
    };
    if version.major != 2 {
        return Err(ParseError::Unsupported(Unsupported::StreamVersion {
            major: version.major,
            minor: version.minor,
        }));
    }
    let duration_index = header(bits.read(2))? as usize;
    let base_duration = [512, 480, 384]
        .get(duration_index)
        .ok_or(ParseError::Corrupt(Corruption::DurationIndex))?;
    let frame_duration_ticks = base_duration * (header(bits.read(3))? + 1);
    let clock_index = header(bits.read(2))? as usize;
    let clock_rate_hz = *[32_000, 44_100, 48_000]
        .get(clock_index)
        .ok_or(ParseError::Corrupt(Corruption::ClockIndex))?;
    let timestamp = if header(bits.read(1))? != 0 {
        Some((u64::from(header(bits.read(32))?) << 4) | u64::from(header(bits.read(4))?))
    } else {
        None
    };
    let multiplier = 1 << header(bits.read(2))?;
    Ok((
        NavigationParameters {
            full_channel_mix: full_mix,
            version,
            clock_rate_hz,
            frame_duration_ticks,
            sample_rate_hz: clock_rate_hz * multiplier,
            samples_per_frame: frame_duration_ticks * multiplier,
            reserved_stream: !full_mix && header(bits.read(1))? != 0,
            interactivity_limits_present: !full_mix && header(bits.read(1))? != 0,
        },
        timestamp,
    ))
}

fn read_count(bits: &mut Bits<'_>, implied: Option<usize>) -> Result<usize, ParseError> {
    let count = if let Some(implied) = implied {
        implied
    } else {
        header(bits.variable([2, 4, 6, 8]))? as usize
    };
    if count > MAX_CHUNKS {
        return Err(ParseError::Corrupt(Corruption::ChunkCount));
    }
    Ok(count)
}

fn advance(start: usize, size: usize) -> Result<usize, ParseError> {
    start
        .checked_add(size)
        .filter(|&end| end <= MAX_FRAME_BYTES)
        .ok_or(ParseError::Corrupt(Corruption::FrameSize))
}

fn validate_metadata_crc(bytes: &[u8], locations: &[MetadataLocation]) -> Result<(), ParseError> {
    for location in locations.iter().filter(|location| location.crc) {
        let start = location.start as usize;
        let end = start + usize::from(location.size);
        let payload_end = end - 2;
        if crc16(&bytes[start..payload_end])
            != u16::from_be_bytes(bytes[payload_end..end].try_into().unwrap())
        {
            return Err(ParseError::Corrupt(Corruption::MetadataCrc));
        }
    }
    Ok(())
}
